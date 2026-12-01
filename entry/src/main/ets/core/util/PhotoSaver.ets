import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { Logger } from './Logger';

const TAG: string = 'PhotoSaver';
/** showAssetsCreationDialog 单次上限（超出分批，每批各弹一次系统确认） */
const BATCH_LIMIT: number = 100;
/** 文件名非法字符（PhotoCreationConfig.title 约束：\ / : * ? " ' ` < > | { } [ ]） */
const INVALID_TITLE_CHARS: RegExp = /[^a-zA-Z0-9._\- ]/g;
const TITLE_MAX_TOTAL: number = 255;

/** 保存结果：savedPaths=已写入图库的源文件路径；userDenied=用户在系统弹窗拒绝；failedCount=图库拒收数 */
export class PhotoSaveOutcome {
  savedPaths: Array<string> = [];
  userDenied: boolean = false;
  failedCount: number = 0;
}

/** 单文件保存配置（title 无扩展名 + 扩展名 + 图库类型） */
class SaveConfig {
  title: string = '';
  extension: string = '';
  isVideo: boolean = false;
}

/**
 * 存入系统图库助手（docs/02 §7）：
 * 主路径 photoAccessHelper.showAssetsCreationDialog（API 12+，多文件一次弹窗一次确认），
 * 用户同意返回已创建的可写 URI 列表，应用随后将文件内容写入 URI 完成入库；
 * 用户拒绝返回空列表（本次不保存）。每次保存动作必弹系统确认，无任何静默保存路径。
 */
export class PhotoSaver {
  /** 批量保存到系统图库（每次调用弹系统保存确认弹窗；>100 自动分批各弹一次） */
  static async saveToGallery(context: common.Context, filePaths: Array<string>): Promise<PhotoSaveOutcome> {
    const outcome = new PhotoSaveOutcome();
    for (let start = 0; start < filePaths.length; start += BATCH_LIMIT) {
      const end: number = Math.min(start + BATCH_LIMIT, filePaths.length);
      const batch: Array<string> = filePaths.slice(start, end);
      try {
        await PhotoSaver.saveBatch(context, batch, outcome);
      } catch (e) {
        // 单批异常不中断后续批次，也不删任何文件
        Logger.warn(TAG, '保存批次异常: ' + Logger.errText(e));
        outcome.failedCount += batch.length;
      }
      // 用户拒绝即终止后续批次（保持"拒绝则本次全部不保存"语义）
      if (outcome.userDenied) {
        break;
      }
    }
    return outcome;
  }

  private static async saveBatch(context: common.Context, batch: Array<string>,
    outcome: PhotoSaveOutcome): Promise<void> {
    const srcUris: Array<string> = [];
    const configs: Array<photoAccessHelper.PhotoCreationConfig> = [];
    for (const path of batch) {
      const cfg: SaveConfig = PhotoSaver.buildConfig(path);
      srcUris.push('file://' + path);
      configs.push({
        title: cfg.title,
        fileNameExtension: cfg.extension,
        photoType: cfg.isVideo ? photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE
      });
    }
    const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(context);
    // 系统保存确认弹窗：同意返回已创建可写 URI；拒绝返回空列表
    const dstUris: Array<string> = await helper.showAssetsCreationDialog(srcUris, configs);
    if (dstUris.length === 0) {
      outcome.userDenied = true;
      return;
    }
    for (let i = 0; i < batch.length; i++) {
      const dstUri: string = i < dstUris.length ? dstUris[i] : '';
      // 失败项以错误码字符串（如 '-3006'）代替 URI 返回
      if (dstUri.indexOf('://') < 0) {
        outcome.failedCount++;
        continue;
      }
      try {
        PhotoSaver.copyInto(batch[i], dstUri);
        outcome.savedPaths.push(batch[i]);
      } catch (e) {
        outcome.failedCount++;
        Logger.warn(TAG, '写入图库 URI 失败: ' + Logger.errText(e));
      }
    }
  }

  /** 把源文件内容写入图库已创建的可写 URI（fd 级拷贝） */
  private static copyInto(srcPath: string, dstUri: string): void {
    const srcFile = fileIo.openSync(srcPath, fileIo.OpenMode.READ_ONLY);
    try {
      const dstFile = fileIo.openSync(dstUri, fileIo.OpenMode.READ_WRITE);
      try {
        fileIo.copyFile(srcFile.fd, dstFile.fd);
      } finally {
        try {
          fileIo.closeSync(dstFile);
        } catch (e) {
          Logger.debug(TAG, '关闭目标文件忽略');
        }
      }
    } finally {
      try {
        fileIo.closeSync(srcFile);
      } catch (e) {
        Logger.debug(TAG, '关闭源文件忽略');
      }
    }
  }

  /** 从文件名派生保存配置：title 去扩展名+去非法字符；.mov/.mp4 判视频；无扩展名按类型兜底 */
  private static buildConfig(path: string): SaveConfig {
    const cfg: SaveConfig = new SaveConfig();
    let name: string = path;
    const slash: number = path.lastIndexOf('/');
    if (slash >= 0) {
      name = path.substring(slash + 1);
    }
    let title: string = name;
    let ext: string = '';
    const dot: number = name.lastIndexOf('.');
    if (dot > 0) {
      title = name.substring(0, dot);
      ext = name.substring(dot + 1).toLowerCase();
    }
    cfg.title = title.replace(INVALID_TITLE_CHARS, '_').substring(0, Math.max(1, TITLE_MAX_TOTAL - ext.length - 1));
    cfg.isVideo = ext === 'mov' || ext === 'mp4';
    if (ext === '') {
      ext = cfg.isVideo ? 'mp4' : 'jpg';
    }
    cfg.extension = ext;
    return cfg;
  }
}
