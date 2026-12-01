import { fileIo } from '@kit.CoreFileKit';
import { CameraClient } from '../ptp/CameraClient';
import { DownloadState, ObjectItem } from '../../model/CameraTypes';
import { Logger } from '../util/Logger';

const TAG: string = 'DownloadTask';
const CHUNK_SIZE: number = 256 * 1024;

/**
 * 单对象下载任务（docs/02 第 7 节）：
 * - 小文件（≤256KB）GetObject 整取
 * - 大文件 GetPartialObject 按 256KB 分块循环，进度写入 item，可取消
 * - 落盘到 context.cacheDir 临时文件，成功返回文件路径；失败/取消清理未完成文件
 */
export class DownloadTask {
  private client: CameraClient;
  private item: ObjectItem;
  private cacheDir: string;
  private cancelled: boolean = false;

  constructor(client: CameraClient, item: ObjectItem, cacheDir: string) {
    this.client = client;
    this.item = item;
    this.cacheDir = cacheDir;
  }

  cancel(): void {
    this.cancelled = true;
  }

  isCancelled(): boolean {
    return this.cancelled;
  }

  /** 执行下载，成功返回落盘路径 */
  async run(): Promise<string> {
    this.checkCancelled();
    this.item.downloadState = DownloadState.Downloading;
    this.item.downloadProgress = 0;
    const path = this.cacheDir + '/' + DownloadTask.safeName(this.item.name);
    const file = fileIo.openSync(path, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      if (this.item.size <= CHUNK_SIZE) {
        const buf = await this.client.getObject(this.item.handle);
        this.checkCancelled();
        fileIo.writeSync(file.fd, buf);
        this.item.downloadProgress = 100;
      } else {
        let offset = 0;
        while (offset < this.item.size) {
          this.checkCancelled();
          const want = Math.min(CHUNK_SIZE, this.item.size - offset);
          const chunk = await this.client.getObjectPartial(this.item.handle, offset, want);
          fileIo.writeSync(file.fd, chunk);
          offset += chunk.byteLength;
          this.item.downloadProgress = Math.floor(offset * 100 / this.item.size);
        }
      }
      this.item.downloadState = DownloadState.Completed;
      return path;
    } catch (e) {
      if (this.cancelled) {
        this.item.downloadState = DownloadState.Cancelled;
      } else {
        this.item.downloadState = DownloadState.Failed;
      }
      // 失败/取消一律清理半成品：损坏缓存曾致建源失败并引发 release 空引用崩溃（BUG10）
      DownloadTask.removeFile(path);
      throw new Error(Logger.errText(e));
    } finally {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        Logger.debug(TAG, '关闭临时文件忽略');
      }
    }
  }

  private checkCancelled(): void {
    if (this.cancelled) {
      throw new Error('下载已取消');
    }
  }

  /** 文件名安全化（跨文件拼 cache 路径共用：预览页/保存流程） */
  static safeName(name: string): string {
    return name.replace(/[^a-zA-Z0-9._-]/g, '_');
  }

  /** 删除缓存文件（半成品清理；不存在时忽略） */
  static removeFile(path: string): void {
    try {
      fileIo.unlinkSync(path);
    } catch (e) {
      Logger.debug(TAG, '删除未完成文件忽略');
    }
  }

  /** 缓存完整性判定：文件存在且大小与对象 compressedSize 一致（防半成品/损坏文件被复用，BUG10） */
  static isCacheComplete(cacheDir: string, item: ObjectItem): boolean {
    const path = cacheDir + '/' + DownloadTask.safeName(item.name);
    try {
      fileIo.accessSync(path);
      const stat = fileIo.statSync(path);
      return stat.size === item.size;
    } catch (e) {
      return false;
    }
  }
}
