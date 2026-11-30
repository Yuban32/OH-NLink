import { CameraConnection } from '../core/camera/CameraConnection';
import { LiveViewFps } from '../core/camera/LiveViewEngine';
import { AppSettings } from '../core/util/AppSettings';
import { Logger } from '../core/util/Logger';

const TAG: string = 'SettingsPage';

/** 帧率档位展示名 */
function fpsLabel(fps: number): string {
  switch (fps) {
    case LiveViewFps.LOW:
      return '省电 10fps';
    case LiveViewFps.HIGH:
      return '流畅 24fps';
    case LiveViewFps.MID:
      return '标准 15fps';
    default:
      return '标准 15fps';
  }
}

/**
 * 设置页（docs/02 第 5 节路由表 Settings）：
 * - 取景帧率档位（省电/标准/流畅，即时生效并持久化）
 * - 下载偏好（RAW+JPEG 双格式时批量下载仅取 JPEG）
 * - 调试日志开关
 */
@Builder
export function settingsBuilder() {
  SettingsPage()
}

@ComponentV2
struct SettingsPage {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local liveViewFps: number = LiveViewFps.MID;
  @Local logEnabled: boolean = true;
  @Local skipRaw: boolean = false;
  @Local debugAddr: string = '';
  private static readonly FPS_OPTIONS: Array<number> =
    [LiveViewFps.LOW, LiveViewFps.MID, LiveViewFps.HIGH];

  aboutToAppear(): void {
    this.liveViewFps = this.conn.getLiveViewFps();
    this.logEnabled = Logger.isEnabled();
    const ctx = getContext(this);
    AppSettings.getBool(ctx, AppSettings.KEY_LOG_ENABLED, true).then((v: boolean): void => {
      this.logEnabled = v;
      Logger.setEnabled(v);
    });
    AppSettings.getBool(ctx, AppSettings.KEY_SKIP_RAW, false).then((v: boolean): void => {
      this.skipRaw = v;
    });
    AppSettings.getString(ctx, AppSettings.KEY_DEBUG_CAMERA_ADDR, '').then((v: string): void => {
      this.debugAddr = v;
    });
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 16 }) {
          this.connCard()
          this.fpsCard()
          this.downloadCard()
          this.logCard()
          Text('设置即时生效并保存在本机')
            .fontSize(12)
            .fontColor('#AAAAAA')
        }
        .width('100%')
        .padding(16)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .title('设置')
  }

  @Builder
  connCard() {
    Column({ space: 8 }) {
      Text('连接')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      Text('相机地址（可选）')
        .fontSize(14)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      TextInput({ text: this.debugAddr, placeholder: '192.168.1.1 或 192.168.1.1:15740' })
        .fontSize(14)
        .height(44)
        .backgroundColor('#FFFFFF')
        .onChange((v: string) => {
          this.debugAddr = v;
        })
        .onSubmit(() => {
          this.applyDebugAddr();
        })
        .onBlur(() => {
          this.applyDebugAddr();
        })
      Text('填写后优先连接该地址，失败再自动探测网关。适用于相机加入局域网（地址非网关）或模拟器联调场景；留空恢复自动探测。')
        .fontSize(12)
        .fontColor('#AAAAAA')
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  fpsCard() {
    Column({ space: 12 }) {
      Text('取景帧率档位')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      Row({ space: 8 }) {
        ForEach(SettingsPage.FPS_OPTIONS, (v: number) => {
          Text(fpsLabel(v))
            .fontSize(13)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(8)
            .backgroundColor(this.liveViewFps === v ? '#2E7D32' : '#F2F3F5')
            .fontColor(this.liveViewFps === v ? '#FFFFFF' : '#333333')
            .onClick(() => {
              this.applyFps(v);
            })
        }, (v: number) => v.toString())
      }
      .width('100%')
      Text('档位越高画面越流畅，耗电与发热相应增加')
        .fontSize(12)
        .fontColor('#AAAAAA')
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  downloadCard() {
    Column({ space: 8 }) {
      Text('下载偏好')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      Row() {
        Column({ space: 4 }) {
          Text('RAW+JPEG 双格式仅下载 JPEG')
            .fontSize(14)
            .fontColor('#333333')
          Text('开启后批量下载时跳过 .NEF 原始文件')
            .fontSize(12)
            .fontColor('#AAAAAA')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.skipRaw })
          .onChange((isOn: boolean) => {
            this.applySkipRaw(isOn);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  logCard() {
    Column({ space: 8 }) {
      Text('诊断')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      Row() {
        Text('输出调试日志')
          .fontSize(14)
          .fontColor('#333333')
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.logEnabled })
          .onChange((isOn: boolean) => {
            this.applyLog(isOn);
          })
      }
      .width('100%')
      Text('关闭后应用不再输出 hilog 日志，可减少性能开销')
        .fontSize(12)
        .fontColor('#AAAAAA')
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  private applyFps(fps: number): void {
    this.liveViewFps = fps;
    this.conn.setLiveViewFps(fps).catch((e: Error): void => {
      Logger.debug(TAG, '保存取景帧率失败: ' + e.message);
    });
  }

  private applySkipRaw(isOn: boolean): void {
    this.skipRaw = isOn;
    AppSettings.putBool(getContext(this), AppSettings.KEY_SKIP_RAW, isOn);
  }

  private applyLog(isOn: boolean): void {
    this.logEnabled = isOn;
    Logger.setEnabled(isOn);
    AppSettings.putBool(getContext(this), AppSettings.KEY_LOG_ENABLED, isOn);
  }

  /** 调试用相机地址：提交/失焦时持久化（非法格式连接时被忽略，自动落回探测） */
  private applyDebugAddr(): void {
    AppSettings.putString(getContext(this), AppSettings.KEY_DEBUG_CAMERA_ADDR, this.debugAddr.trim());
  }
}
