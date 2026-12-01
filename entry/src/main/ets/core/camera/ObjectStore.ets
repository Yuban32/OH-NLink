import { image } from '@kit.ImageKit';
import { CameraClient } from '../ptp/CameraClient';
import { ObjectInfoParsed } from '../ptp/Datasets';
import { DownloadState, ObjectItem } from '../../model/CameraTypes';
import { Logger } from '../util/Logger';
import { DownloadTask } from './DownloadTask';

const TAG: string = 'ObjectStore';
const THUMB_LRU_CAPACITY: number = 96;
/** 缩略图解码上限（长边 px：覆盖 3/4/6 列断点物理像素需求，仅缩小不放大） */
const THUMB_DECODE_EDGE: number = 512;

/** 缩略图内存 LRU（docs/02 第 7 节：上限 96 张 PixelMap，Map 手写按插入序淘汰） */
class ThumbLru {
  private maps: Map<number, image.PixelMap> = new Map<number, image.PixelMap>();
  private readonly capacity: number;

  constructor(capacity: number) {
    this.capacity = capacity;
  }

  get(handle: number): image.PixelMap | undefined {
    const pm = this.maps.get(handle);
    if (pm !== undefined) {
      // 访问即刷新为最新（Map 保持插入序：先删后放）
      this.maps.delete(handle);
      this.maps.set(handle, pm);
    }
    return pm;
  }

  put(handle: number, pm: image.PixelMap): void {
    if (this.maps.has(handle)) {
      this.maps.delete(handle);
    }
    this.maps.set(handle, pm);
    while (this.maps.size > this.capacity) {
      let oldestKey: number | undefined = undefined;
      for (const key of this.maps.keys()) {
        oldestKey = key;
        break;
      }
      if (oldestKey === undefined) {
        break;
      }
      const evicted = this.maps.get(oldestKey);
      this.maps.delete(oldestKey);
      if (evicted !== undefined) {
        evicted.release();
      }
    }
  }

  clear(): void {
    for (const pm of this.maps.values()) {
      pm.release();
    }
    this.maps.clear();
  }
}

/**
 * 影库（docs/02 第 7 节）：对象列表（新→旧）、缩略图（GetThumb + LRU）、下载任务管理。
 * 列表流程：GetStorageIDs → GetObjectHandles(storageId) → 逐个 GetObjectInfo。
 */
export class ObjectStore {
  private client: CameraClient;
  private lru: ThumbLru = new ThumbLru(THUMB_LRU_CAPACITY);
  private activeTasks: Map<number, DownloadTask> = new Map<number, DownloadTask>();
  items: Array<ObjectItem> = [];

  constructor(client: CameraClient) {
    this.client = client;
  }

  /** 拉取全部存储的对象列表（按拍摄时间新→旧排序），返回条目数 */
  async loadAll(): Promise<number> {
    const storageIds = await this.client.getStorageIds();
    const handles: Array<number> = [];
    for (const sid of storageIds) {
      const list = await this.client.getObjectHandles(sid);
      for (const h of list) {
        if (handles.indexOf(h) < 0) {
          handles.push(h);
        }
      }
    }
    const loaded: Array<ObjectItem> = [];
    for (const h of handles) {
      try {
        const info: ObjectInfoParsed = await this.client.getObjectInfo(h);
        loaded.push(new ObjectItem(h, info.storageId, info.filename, info.objectFormat, info.compressedSize, info.captureDate));
      } catch (e) {
        Logger.warn(TAG, 'GetObjectInfo 失败 handle=' + h + '，跳过');
      }
    }
    // 最新优先加固：captureDate 新→旧；日期缺失或同刻（RAW+JPEG 对）时尼康句柄新→旧兜底
    // （尼康句柄随创建单调递增 ≈ 最新；空日期时旧排序退化为相机返回顺序=旧→新观感）
    loaded.sort((a: ObjectItem, b: ObjectItem): number => {
      if (a.captureDate !== '' && b.captureDate !== '') {
        if (a.captureDate !== b.captureDate) {
          return a.captureDate < b.captureDate ? 1 : -1;
        }
        return b.handle - a.handle;
      }
      return b.handle - a.handle;
    });
    this.items = loaded;
    return loaded.length;
  }

  /** 取缩略图（优先 LRU 缓存），成功后写入 item.thumb；≤512px 有界解码（仅缩小不放大） */
  async loadThumb(item: ObjectItem): Promise<void> {
    const cached = this.lru.get(item.handle);
    if (cached !== undefined) {
      item.thumb = cached;
      return;
    }
    const buf = await this.client.getThumb(item.handle);
    const source = image.createImageSource(buf);
    if (source === undefined) {
      throw new Error('缩略图解码失败');
    }
    const pm = await ObjectStore.decodeCapped(source, THUMB_DECODE_EDGE);
    await source.release();
    this.lru.put(item.handle, pm);
    item.thumb = pm;
  }

  /**
   * 有界解码：maxEdge<=0 不限（原图档）；源长边更小时原样解码（仅缩小、绝不放大，
   * 防止尼康 ~160×120 内嵌缩略图被 desiredSize 放大变糊）；否则双维显式按比例缩放
   */
  static async decodeCapped(source: image.ImageSource, maxEdge: number): Promise<image.PixelMap> {
    if (maxEdge <= 0) {
      return source.createPixelMap();
    }
    const info = await source.getImageInfo();
    const longEdge = Math.max(info.size.width, info.size.height);
    if (longEdge <= maxEdge) {
      return source.createPixelMap();
    }
    const ratio = maxEdge / longEdge;
    const opts: image.DecodingOptions = {
      desiredSize: { width: Math.round(info.size.width * ratio), height: Math.round(info.size.height * ratio) }
    };
    return source.createPixelMap(opts);
  }

  /**
   * 大图预览加载（预览页用）：cacheDir 下已有完整缓存文件（大小与 compressedSize
   * 一致）则直接解码，否则下载原图后按 maxEdge 解码（0=全分辨率）；大小相符仍
   * 无法建源（内容损坏）自动重下一次。item 处于批量下载中时 download() 抛
   * "该对象正在下载"，由调用方展示重试态。
   */
  async loadPreview(item: ObjectItem, cacheDir: string, maxEdge: number): Promise<image.PixelMap> {
    const path = cacheDir + '/' + DownloadTask.safeName(item.name);
    // 缓存完整性校验：半成品/损坏文件一律删除重下（BUG10：损坏缓存致 createImageSource
    // 返回 undefined，finally 内 release 再抛 "release of undefined" 掩盖真实解码错误）
    if (!DownloadTask.isCacheComplete(cacheDir, item)) {
      DownloadTask.removeFile(path);
      await this.download(item, cacheDir);
    }
    let source = image.createImageSource('file://' + path);
    if (source === undefined) {
      // 大小相符仍建源失败（内容损坏）：重下一次，仍失败抛可读错误交由错误卡展示
      DownloadTask.removeFile(path);
      await this.download(item, cacheDir);
      source = image.createImageSource('file://' + path);
      if (source === undefined) {
        throw new Error('图片解码失败（文件可能损坏）');
      }
    }
    try {
      return await ObjectStore.decodeCapped(source, maxEdge);
    } finally {
      await source.release();
    }
  }

  /** 下载对象到 cacheDir，返回文件路径（进度/状态写入 item；大文件分块可取消） */
  async download(item: ObjectItem, cacheDir: string): Promise<string> {
    const existing = this.activeTasks.get(item.handle);
    if (existing !== undefined) {
      throw new Error('该对象正在下载');
    }
    const task = new DownloadTask(this.client, item, cacheDir);
    this.activeTasks.set(item.handle, task);
    try {
      const path = await task.run();
      this.activeTasks.delete(item.handle);
      return path;
    } catch (e) {
      this.activeTasks.delete(item.handle);
      throw new Error(Logger.errText(e));
    }
  }

  /** 取消下载（进行中的任务在下一个分块边界停止） */
  cancelDownload(item: ObjectItem): void {
    const task = this.activeTasks.get(item.handle);
    if (task !== undefined) {
      task.cancel();
    }
  }

  isDownloading(item: ObjectItem): boolean {
    return item.downloadState === DownloadState.Downloading;
  }

  /** 清空列表与缩略图缓存（断开连接时调用；进行中的任务会随连接断开自行失败） */
  clear(): void {
    for (const item of this.items) {
      item.thumb = undefined;
      item.downloadState = DownloadState.NotStarted;
      item.downloadProgress = 0;
    }
    this.items = [];
    this.lru.clear();
    this.activeTasks.clear();
  }
}
