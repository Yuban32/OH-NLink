import { CameraConnection } from '../core/camera/CameraConnection';
import { AppSettings } from '../core/util/AppSettings';
import { Logger } from '../core/util/Logger';
import { PhotoSaver, SaveDir } from '../core/util/PhotoSaver';
import { ConnState } from '../model/CameraTypes';
import { connStateLabel, fpsLabel, previewQualityLabel, stateColor } from './ConnStateUi';

const TAG: string = 'SettingsPage';

/**
 * 设置页（docs/02 第 5 节；Rev.4：原页签 2 改 Navigation 子页 Settings，去页签栏）——混合式二级菜单：
 * - 顶部连接状态卡：状态圆点 + 文案/原因 + 型号电量 + 断开按钮
 * - 推页子项（行尾 chevron）：相机信息 / 相机地址 / 取景帧率（右侧当前档位）/ 关于镜桥
 * - 内联 Toggle：跳过 RAW 下载 / 调试日志
 * - 入口：拍摄页右下齿轮（在线）、向导页右上齿轮（离线保底，可配置调试地址）
 */
@Builder
export function settingsBuilder() {
  SettingsPage()
}

@ComponentV2
export struct SettingsPage {
  conn: CameraConnection = CameraConnection.getInstance();
  navPathStack: NavPathStack = new NavPathStack();
  @Local skipRaw: boolean = false;
  @Local logEnabled: boolean = true;
  @Local saveDirName: string = '';

  aboutToAppear(): void {
    this.logEnabled = Logger.isEnabled();
    const ctx = getContext(this);
    AppSettings.getBool(ctx, AppSettings.KEY_LOG_ENABLED, true).then((v: boolean): void => {
      this.logEnabled = v;
      Logger.setEnabled(v);
    });
    AppSettings.getBool(ctx, AppSettings.KEY_SKIP_RAW, false).then((v: boolean): void => {
      this.skipRaw = v;
    });
    AppSettings.getString(ctx, AppSettings.KEY_SAVE_DIR_NAME, '').then((v: string): void => {
      this.saveDirName = v;
    });
  }

  build() {
    NavDestination() {
      Scroll() {
        Column() {
          Column({ space: 16 }) {
            this.connCard()
            this.menuCard()
            this.saveLocationCard()
            this.toggleCard()
            Text('设置即时生效并保存在本机')
              .fontSize(12)
              .fontColor('#AAAAAA')
          }
          .width('100%')
          .constraintSize({ maxWidth: 560 })
          .padding({ left: 16, right: 16, top: 16, bottom: 24 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .title('设置')
    .onReady((ctx: NavDestinationContext) => {
      Logger.debug(TAG, 'Settings onReady');
      this.navPathStack = ctx.pathStack;
    })
    // 带结果出栈：触发推入方 onPop 回调（拍摄页据此恢复取景）；直接返回键 pop 无结果不会触发
    .onBackPressed(() => {
      Logger.debug(TAG, 'Settings onBackPressed');
      // pop(true) 会命中 pop(animated?: boolean) 重载而非 pop(result)，必须传非布尔结果触发 onPop
      this.navPathStack.pop(1);
      return true;
    })
  }

  /** 连接状态卡：圆点（忙态转圈）+ 文案 + 型号电量，已连接时提供断开按钮 */
  @Builder
  connCard() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        if (this.isBusy()) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#2E7D32')
        } else {
          Circle({ width: 10, height: 10 })
            .fill(stateColor(this.conn.state))
        }
        Text(connStateLabel(this.conn.state))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#333333')
          .layoutWeight(1)
        if (this.isOnline()) {
          Button('断开')
            .fontSize(13)
            .height(32)
            .padding({ left: 14, right: 14 })
            .backgroundColor('#F2F3F5')
            .fontColor('#C62828')
            .onClick(() => {
              this.conn.disconnect().catch((e: Error): void => {
                Logger.debug(TAG, '断开失败: ' + e.message);
              });
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.isOnline() && this.conn.cameraInfo.model !== '') {
        Text(this.batteryLine())
          .fontSize(13)
          .fontColor('#666666')
          .alignSelf(ItemAlign.Start)
      }
      if (this.conn.stateReason !== '') {
        Text(this.conn.stateReason)
          .fontSize(12)
          .fontColor('#C62828')
          .alignSelf(ItemAlign.Start)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  /** 推页分组：每行点击推入 NavDestination 子页，行尾 chevron */
  @Builder
  menuCard() {
    Column() {
      this.menuRow('相机信息', '型号、固件与电量', '', (): void => {
        this.conn.navStack.pushPathByName('CameraInfo', '');
      })
      this.menuDivider()
      this.menuRow('相机地址', '调试用优先连接地址', '', (): void => {
        this.conn.navStack.pushPathByName('ConnAddr', '');
      })
      this.menuDivider()
      this.fpsMenuRow()
      this.menuDivider()
      this.previewQualityMenuRow()
      this.menuDivider()
      this.menuRow('关于镜桥', '版本与协议说明', '', (): void => {
        this.conn.navStack.pushPathByName('About', '');
      })
    }
    .width('100%')
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
  }

  /**
   * 取景帧率行：右侧当前档位必须直读 @Trace（多参数 @Builder 传参按值捕获不刷新，
   * 返回本页时档位变更不会重算，见 docs/03 §7 记录 #11）
   */
  @Builder
  fpsMenuRow() {
    Row() {
      Column({ space: 2 }) {
        Text('取景帧率')
          .fontSize(15)
          .fontColor('#333333')
        Text('取景流畅度与耗电')
          .fontSize(12)
          .fontColor('#999999')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(fpsLabel(this.conn.prefFps))
        .fontSize(13)
        .fontColor('#2E7D32')
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor(['#CCCCCC'])
        .margin({ left: 4 })
    }
    .width('100%')
    .padding(16)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.conn.navStack.pushPathByName('LiveViewFps', '');
    })
  }

  /**
   * 大图预览质量行：右侧当前档位直读 @Trace（多参数 @Builder 传参按值捕获不刷新，
   * 与 fpsMenuRow 同理）；子页切换档位后返回本页自动重显
   */
  @Builder
  previewQualityMenuRow() {
    Row() {
      Column({ space: 2 }) {
        Text('大图预览质量')
          .fontSize(15)
          .fontColor('#333333')
        Text('点击查看大图时的清晰度与加载速度')
          .fontSize(12)
          .fontColor('#999999')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(previewQualityLabel(this.conn.previewQuality))
        .fontSize(13)
        .fontColor('#2E7D32')
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor(['#CCCCCC'])
        .margin({ left: 4 })
    }
    .width('100%')
    .padding(16)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.conn.navStack.pushPathByName('PreviewQuality', '');
    })
  }

  /**
   * 文件保存位置卡：照片/视频（含 RAW）保存目录，点击（重）选。
   * 目录授权为临时授权（应用/设备重启后失效），失效后首次保存会自动重新弹出选择器。
   */
  @Builder
  saveLocationCard() {
    Row() {
      Column({ space: 2 }) {
        Text('文件保存位置')
          .fontSize(15)
          .fontColor('#333333')
        Text(this.saveDirName === '' ? '保存照片/视频（含 RAW）的目录，点击选择' : this.saveDirName)
          .fontSize(12)
          .fontColor('#999999')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.saveDirName === '' ? '未设置' : '更换')
        .fontSize(13)
        .fontColor('#666666')
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor(['#CCCCCC'])
        .margin({ left: 4 })
    }
    .width('100%')
    .padding(16)
    .alignItems(VerticalAlign.Center)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .onClick(() => {
      this.repickSaveDir();
    })
  }

  /** （重）选保存目录：取消保持原设置；选定后立即持久化（同会话后续保存免重选） */
  private async repickSaveDir(): Promise<void> {
    try {
      const dir: SaveDir | undefined = await PhotoSaver.pickSaveDir(getContext(this));
      if (dir === undefined) {
        return;
      }
      this.saveDirName = dir.name;
      await PhotoSaver.putSaveDir(getContext(this), dir);
    } catch (e) {
      Logger.debug(TAG, '选择保存目录失败: ' + Logger.errText(e));
    }
  }

  /** 内联开关分组：跳过 RAW 下载 / 调试日志 */
  @Builder
  toggleCard() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('RAW+JPEG 双格式仅下载 JPEG')
            .fontSize(15)
            .fontColor('#333333')
          Text('开启后批量下载时跳过 .NEF 原始文件')
            .fontSize(12)
            .fontColor('#999999')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.skipRaw })
          .onChange((isOn: boolean) => {
            this.applySkipRaw(isOn);
          })
      }
      .width('100%')
      .padding(16)
      .alignItems(VerticalAlign.Center)

      this.menuDivider()

      Row() {
        Column({ space: 2 }) {
          Text('输出调试日志')
            .fontSize(15)
            .fontColor('#333333')
          Text('关闭后不再输出 hilog，可减少性能开销')
            .fontSize(12)
            .fontColor('#999999')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.logEnabled })
          .onChange((isOn: boolean) => {
            this.applyLog(isOn);
          })
      }
      .width('100%')
      .padding(16)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
  }

  /** 菜单行：标题 + 副标题 + 可选右侧值（绿色）+ chevron */
  @Builder
  menuRow(title: string, subtitle: string, value: string, onTap: () => void) {
    Row() {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor('#333333')
        if (subtitle !== '') {
          Text(subtitle)
            .fontSize(12)
            .fontColor('#999999')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (value !== '') {
        Text(value)
          .fontSize(13)
          .fontColor('#2E7D32')
      }
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor(['#CCCCCC'])
        .margin({ left: 4 })
    }
    .width('100%')
    .padding(16)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  menuDivider() {
    Divider()
      .color('#F0F0F0')
      .margin({ left: 16 })
  }

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  isBusy(): boolean {
    return this.conn.state === ConnState.Probing || this.conn.state === ConnState.Handshaking ||
      this.conn.state === ConnState.Reconnecting;
  }

  batteryLine(): string {
    if (this.conn.cameraInfo.batteryPercent >= 0) {
      return this.conn.cameraInfo.model + ' · 电量 ' + this.conn.cameraInfo.batteryPercent + '%';
    }
    return this.conn.cameraInfo.model;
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
}
