import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const PREF_NAME: string = 'lens_bridge';

/**
 * 应用偏好统一读写（Preferences 封装）。
 * SDK 26 仅保留通用 get/put，读取值经 typeof 收窄为具体类型。
 * 所有方法内部捕获异常：偏好读写失败不阻断功能，返回默认值。
 */
export class AppSettings {
  static readonly KEY_LIVE_VIEW_FPS: string = 'liveview_fps';
  static readonly KEY_LOG_ENABLED: string = 'log_enabled';
  static readonly KEY_SKIP_RAW: string = 'skip_raw';
  static readonly KEY_DEBUG_CAMERA_ADDR: string = 'debug_camera_addr';
  static readonly KEY_PREVIEW_QUALITY: string = 'preview_quality';
  static readonly KEY_SAVE_DIR_URI: string = 'save_dir_uri';
  static readonly KEY_SAVE_DIR_NAME: string = 'save_dir_name';

  static async getNumber(context: common.Context, key: string, def: number): Promise<number> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      const v = await prefs.get(key, def);
      if (typeof v === 'number') {
        return v;
      }
      return def;
    } catch (e) {
      return def;
    }
  }

  static async putNumber(context: common.Context, key: string, value: number): Promise<void> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      await prefs.put(key, value);
      await prefs.flush();
    } catch (e) {
      // 持久化失败不阻断功能
    }
  }

  static async getString(context: common.Context, key: string, def: string): Promise<string> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      const v = await prefs.get(key, def);
      if (typeof v === 'string') {
        return v;
      }
      return def;
    } catch (e) {
      return def;
    }
  }

  static async putString(context: common.Context, key: string, value: string): Promise<void> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      await prefs.put(key, value);
      await prefs.flush();
    } catch (e) {
      // 持久化失败不阻断功能
    }
  }

  static async getBool(context: common.Context, key: string, def: boolean): Promise<boolean> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      const v = await prefs.get(key, def);
      if (typeof v === 'boolean') {
        return v;
      }
      return def;
    } catch (e) {
      return def;
    }
  }

  static async putBool(context: common.Context, key: string, value: boolean): Promise<void> {
    try {
      const prefs = await preferences.getPreferences(context, PREF_NAME);
      await prefs.put(key, value);
      await prefs.flush();
    } catch (e) {
      // 持久化失败不阻断功能
    }
  }
}
