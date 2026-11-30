import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN: number = 0x4E31;

/**
 * 统一日志工具（带全局开关，设置页可关闭）。
 * 说明：debug 级别在 release 构建中可能被编译剔除，关键路径请使用 info/warn/error。
 */
export class Logger {
  private static enabled: boolean = true;

  static isEnabled(): boolean {
    return Logger.enabled;
  }

  static setEnabled(enabled: boolean): void {
    Logger.enabled = enabled;
  }

  static debug(tag: string, msg: string): void {
    if (!Logger.enabled) {
      return;
    }
    hilog.debug(DOMAIN, tag, '%{public}s', msg);
  }

  static info(tag: string, msg: string): void {
    if (!Logger.enabled) {
      return;
    }
    hilog.info(DOMAIN, tag, '%{public}s', msg);
  }

  static warn(tag: string, msg: string): void {
    if (!Logger.enabled) {
      return;
    }
    hilog.warn(DOMAIN, tag, '%{public}s', msg);
  }

  static error(tag: string, msg: string): void {
    if (!Logger.enabled) {
      return;
    }
    hilog.error(DOMAIN, tag, '%{public}s', msg);
  }

  /**
   * catch 错误转可读文本：运行时 socket 拒绝可能是普通对象（非 Error 实例），
   * 直接 String(e) 会丢失错误码输出 "[object Object]"，须取 code/message。
   */
  static errText(e: Object): string {
    const be: BusinessError = e as BusinessError;
    if (typeof be.code === 'number' && typeof be.message === 'string' && be.message.length > 0) {
      return be.code + ': ' + be.message;
    }
    if (e instanceof Error) {
      return e.message;
    }
    try {
      return JSON.stringify(e);
    } catch (ignored) {
      return String(e);
    }
  }
}
