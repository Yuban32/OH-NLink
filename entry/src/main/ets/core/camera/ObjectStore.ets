import { image } from '@kit.ImageKit';
import { CameraClient } from '../ptp/CameraClient';
import { ObjectInfoParsed } from '../ptp/Datasets';
import { DownloadState, ObjectItem } from '../../model/CameraTypes';
import { Logger } from '../util/Logger';
import { DownloadTask } from './DownloadTask';

const TAG: string = 'ObjectStore';
const THUMB_LRU_CAPACITY: number = 96;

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
    loaded.sort((a: ObjectItem, b: ObjectItem): number => {
      if (a.captureDate === b.captureDate) {
        return 0;
      }
      return a.captureDate < b.captureDate ? 1 : -1;
    });
    this.items = loaded;
    return loaded.length;
  }

  /** 取缩略图（优先 LRU 缓存），成功后写入 item.thumb */
  async loadThumb(item: ObjectItem): Promise<void> {
    const cached = this.lru.get(item.handle);
    if (cached !== undefined) {
      item.thumb = cached;
      return;
    }
    const buf = await this.client.getThumb(item.handle);
    const source = image.createImageSource(buf);
    const pm = await source.createPixelMap();
    await source.release();
    this.lru.put(item.handle, pm);
    item.thumb = pm;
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
