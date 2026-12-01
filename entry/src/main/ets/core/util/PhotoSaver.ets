import { fileIo, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppSettings } from './AppSettings';
import { Logger } from './Logger';

const TAG: string = 'PhotoSaver';

/** 保存结果：savedPaths=已成功复制的源文件路径；failedCount=复制失败数；savedDirName=已生效的目标目录名（用户取消时三项均空） */
export class PhotoSaveOutcome {
  savedPaths: Array<string> = [];
  failedCount: number = 0;
  savedDirName: string = '';
}

/** 保存目录（uri 供文件操作；name 用于展示与持久化） */
export class SaveDir {
  uri: string = '';
  name: string = '';
}

/**
 * 文件保存助手（docs/02 §7）：照片/视频（含 .NEF 等 RAW 格式）复制到用户选择的
 * 目录，不再经系统图库（图库拒收 .nef，BUG9）。目录经 DocumentViewPicker.select()
 * 以 DocumentSelectMode.FOLDER 模式选择；该授权为临时授权（应用退出/设备重启后
 * 失效），URI 持久化到偏好仅用于同会话复用——失效后首次保存会自动重新弹出
 * 目录选择器，用户取消则本次不保存。
 */
export class PhotoSaver {
  /** 弹出系统目录选择器（用户取消返回 undefined） */
  static async pickSaveDir(context: common.Context): Promise<SaveDir | undefined> {
    // 文件夹选择：selectMode=FOLDER（targetSdk 26 无独立 selectFolder 方法）
    const options = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const result: Array<string> = await new picker.DocumentViewPicker(context).select(options);
    if (result.length === 0) {
      return undefined;
    }
    const dir: SaveDir = new SaveDir();
    dir.uri = result[0];
    dir.name = PhotoSaver.dirNameOf(dir.uri);
    return dir;
  }

  /** 读取偏好中已保存目录（不校验授权，用于设置页展示与同会话复用探测） */
  static async loadSaveDir(context: common.Context): Promise<SaveDir | undefined> {
    const uri: string = await AppSettings.getString(context, AppSettings.KEY_SAVE_DIR_URI, '');
    if (uri === '') {
      return undefined;
    }
    const dir: SaveDir = new SaveDir();
    dir.uri = uri;
    dir.name = await AppSettings.getString(context, AppSettings.KEY_SAVE_DIR_NAME, '');
    if (dir.name === '') {
      dir.name = PhotoSaver.dirNameOf(uri);
    }
    return dir;
  }

  /** 持久化保存目录（选择器选定后调用） */
  static async putSaveDir(context: common.Context, dir: SaveDir): Promise<void> {
    await AppSettings.putString(context, AppSettings.KEY_SAVE_DIR_URI, dir.uri);
    await AppSettings.putString(context, AppSettings.KEY_SAVE_DIR_NAME, dir.name);
  }

  /** 清除失效的保存目录记录 */
  static async clearSaveDir(context: common.Context): Promise<void> {
    await AppSettings.putString(context, AppSettings.KEY_SAVE_DIR_URI, '');
    await AppSettings.putString(context, AppSettings.KEY_SAVE_DIR_NAME, '');
  }

  /** 批量保存：确保目录可用（已保存且授权有效直接复用，否则重弹选择器），逐文件复制，重名自动加「 (n)」 */
  static async saveToFiles(context: common.Context, filePaths: Array<string>): Promise<PhotoSaveOutcome> {
    const outcome: PhotoSaveOutcome = new PhotoSaveOutcome();
    const dir: SaveDir | undefined = await PhotoSaver.ensureSaveDir(context);
    if (dir === undefined) {
      return outcome; // 用户取消选择目录：本次不保存（三项均空，调用方判「已取消」）
    }
    for (const path of filePaths) {
      try {
        PhotoSaver.copyIntoDir(path, dir.uri);
        outcome.savedPaths.push(path);
      } catch (e) {
        outcome.failedCount++;
        Logger.warn(TAG, '复制到保存目录失败: ' + Logger.errText(e));
      }
    }
    outcome.savedDirName = dir.name;
    return outcome;
  }

  /** 确保已选且授权有效的保存目录：偏好记录探测通过直接复用（同会话免重选），失效则清记录重选 */
  private static async ensureSaveDir(context: common.Context): Promise<SaveDir | undefined> {
    const saved: SaveDir | undefined = await PhotoSaver.loadSaveDir(context);
    if (saved !== undefined && PhotoSaver.probeDir(saved.uri)) {
      return saved;
    }
    if (saved !== undefined) {
      // 授权失效（应用/设备重启后临时授权清除，或目录被删）：清记录后重新选择
      await PhotoSaver.clearSaveDir(context);
    }
    const picked: SaveDir | undefined = await PhotoSaver.pickSaveDir(context);
    if (picked === undefined) {
      return undefined;
    }
    await PhotoSaver.putSaveDir(context, picked);
    return picked;
  }

  /** 探测目录 URI 当前是否可访问（open 支持 docs URI；授权失效/目录被删返回 false） */
  private static probeDir(uri: string): boolean {
    try {
      const dir = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      try {
        fileIo.closeSync(dir);
      } catch (e) {
        // 关闭失败不影响可访问判定
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 复制单文件进保存目录；目标重名时在扩展名前加「 (n)」后缀（n≤99 防死循环） */
  private static copyIntoDir(srcPath: string, dirUri: string): void {
    const fileName: string = srcPath.substring(srcPath.lastIndexOf('/') + 1);
    let stem: string = fileName;
    let ext: string = '';
    const dot: number = fileName.lastIndexOf('.');
    if (dot > 0) {
      stem = fileName.substring(0, dot);
      ext = fileName.substring(dot); // 含点
    }
    let dstUri: string = dirUri + '/' + fileName;
    for (let n = 1; n <= 99; n++) {
      if (!PhotoSaver.fileExists(dstUri)) {
        break;
      }
      dstUri = dirUri + '/' + stem + ' (' + n + ')' + ext;
    }
    const src = fileIo.openSync(srcPath, fileIo.OpenMode.READ_ONLY);
    try {
      const dst = fileIo.openSync(dstUri,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.copyFile(src.fd, dst.fd);
      } finally {
        try {
          fileIo.closeSync(dst);
        } catch (e) {
          Logger.debug(TAG, '关闭目标文件忽略');
        }
      }
    } finally {
      try {
        fileIo.closeSync(src);
      } catch (e) {
        Logger.debug(TAG, '关闭源文件忽略');
      }
    }
  }

  /** 目标 URI 是否已存在（open 探测，支持 docs URI；不存在/无权访问返回 false） */
  private static fileExists(uri: string): boolean {
    try {
      const f = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      try {
        fileIo.closeSync(f);
      } catch (e) {
        // 忽略
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 从目录 URI 提取末段名（file://…/旅行照片 → 旅行照片；解析失败回退「已选目录」） */
  private static dirNameOf(uri: string): string {
    const clean: string = uri.endsWith('/') ? uri.substring(0, uri.length - 1) : uri;
    const slash: number = clean.lastIndexOf('/');
    if (slash < 0 || slash === clean.length - 1) {
      return '已选目录';
    }
    const raw: string = clean.substring(slash + 1);
    if (raw === '') {
      return '已选目录';
    }
    try {
      return decodeURIComponent(raw);
    } catch (e) {
      return raw;
    }
  }
}
