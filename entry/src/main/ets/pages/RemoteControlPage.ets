import { image } from '@kit.ImageKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { ObjectStore } from '../core/camera/ObjectStore';
import { ObjectInfoParsed, PropDescParsed } from '../core/ptp/Datasets';
import { NikonEvents, NikonOps } from '../core/ptp/NikonVendor';
import { PtpEventCode, PtpPropCode } from '../core/ptp/PtpConstants';
import { PtpEvent } from '../core/ptp/PtpSession';
import { ConnState, ObjectItem, PropValue } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';

const TAG: string = 'RemoteControlPage';
const TOAST_DURATION_MS: number = 2000;

/** 拍摄参数只读格式化（数值单位依 PTP 规范，待真机验证） */
function formatPropValue(code: number, value: number, text: string, isString: boolean): string {
  if (isString) {
    return text === '' ? '--' : text;
  }
  switch (code) {
    case PtpPropCode.F_NUMBER:
      // FNumber 单位 0.01（560 → f/5.6）
      if (value <= 0) {
        return '--';
      }
      if (value % 100 === 0) {
        return 'f/' + (value / 100);
      }
      return 'f/' + (value / 100).toFixed(1);
    case PtpPropCode.EXPOSURE_TIME:
      // ExposureTime 单位 0.1ms（记录 #1 USB 实测：333=1/30s）；
      // 旧公式误用 100000（10 倍偏差），1/30s 会被显示成 1/300
      if (value <= 0) {
        return '--';
      }
      if (value >= 10000) {
        return (value / 10000).toFixed(1) + 's';
      }
      return '1/' + Math.round(10000 / value);
    case PtpPropCode.EXPOSURE_INDEX:
      if (value <= 0) {
        return '--';
      }
      return 'ISO ' + value;
    case PtpPropCode.EXPOSURE_BIAS:
      // ExposureBias 单位 0.001EV
      if (value === 0) {
        return '0';
      }
      return (value > 0 ? '+' : '') + (value / 1000).toFixed(1);
    default:
      return value.toString();
  }
}

/**
 * 遥控拍摄页（docs/02 第 5 节 RemoteControl）：
 * - 取景流大图（绑定 LiveViewEngine.currentFrame），点按取景区域触发 AfDrive
 * - 底部极简控制条：快门 + AF
 * - 拍后回显：ObjectAdded 事件 → GetObjectInfo → GetThumb → 右下角缩略图
 * - 顶部参数只读条：光圈/快门/ISO/EV（GetDevicePropDesc，只读）
 * - 生命周期：onShown 自动开流（Ready 且支持），onHidden/销毁停流（EndLiveView）
 */
@Builder
export function remoteControlBuilder() {
  RemoteControlPage()
}

@ComponentV2
struct RemoteControlPage {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local busyAction: boolean = false;
  @Local toastMsg: string = '';
  @Local capturedThumb: image.PixelMap | undefined = undefined;
  @Local capturedLabel: string = '';
  props: Array<PropValue> = [
    new PropValue(PtpPropCode.F_NUMBER, '光圈'),
    new PropValue(PtpPropCode.EXPOSURE_TIME, '快门'),
    new PropValue(PtpPropCode.EXPOSURE_INDEX, 'ISO'),
    new PropValue(PtpPropCode.EXPOSURE_BIAS, 'EV')
  ];
  private toastTimer: number = -1;

  private readonly onCameraEvent = (ev: PtpEvent): void => {
    if (ev.eventCode === PtpEventCode.CAPTURE_COMPLETE ||
      ev.eventCode === NikonEvents.CAPTURE_COMPLETE_REC_IN_SDRAM) {
      this.showToast('拍摄完成');
    } else if (ev.eventCode === PtpEventCode.DEVICE_PROP_CHANGED) {
      this.refreshProps();
    } else if (ev.eventCode === PtpEventCode.OBJECT_ADDED) {
      if (ev.params.length > 0) {
        this.fetchCapturedPreview(ev.params[0]);
      }
    } else if (ev.eventCode === NikonEvents.OBJECT_ADDED_IN_SDRAM) {
      // 尼康 SDRAM 拍摄走私有事件（竞品真机互证：标准 0x4002 延迟或不来）；
      // 0xFFFF0001 为无句柄哨兵（双拍等场景），跳过回显
      if (ev.params.length > 0 && ev.params[0] !== NikonEvents.HANDLE_NONE) {
        this.fetchCapturedPreview(ev.params[0]);
      }
    }
  };

  aboutToAppear(): void {
    // 注意：CameraConnection 事件监听为单槽位，页面可见期间注册，离开时注销
    this.conn.registerCameraEventListener(this.onCameraEvent);
  }

  aboutToDisappear(): void {
    this.conn.unregisterCameraEventListener(this.onCameraEvent);
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    this.safeStopLiveView();
  }

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  canCapture(): boolean {
    return this.isOnline() && !this.busyAction;
  }

  canAf(): boolean {
    if (!this.isOnline() || this.busyAction) {
      return false;
    }
    const client = this.conn.getClient();
    return client !== undefined && client.hasOp(NikonOps.AF_DRIVE);
  }

  build() {
    NavDestination() {
      Column() {
        this.paramBar()
        this.liveArea()
        this.controlBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
    }
    .title('遥控拍摄')
    .onShown(() => {
      this.onPageShown();
    })
    .onHidden(() => {
      this.safeStopLiveView();
    })
  }

  /** 顶部参数只读条（光圈/快门/ISO/EV） */
  @Builder
  paramBar() {
    Row() {
      ForEach(this.props, (pv: PropValue) => {
        Column({ space: 2 }) {
          Text(pv.label)
            .fontSize(10)
            .fontColor('#999999')
          Text(pv.display)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
      }, (pv: PropValue) => pv.code.toString())
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  /** 取景区：画面 / 占位 + 拍后回显 + 轻提示 */
  @Builder
  liveArea() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.conn.liveView !== undefined) {
        if (this.conn.liveView.currentFrame !== undefined) {
          Image(this.conn.liveView.currentFrame)
            .objectFit(ImageFit.Contain)
            .width('100%')
            .height('100%')
            .onClick(() => {
              this.doAfDrive();
            })
        } else if (this.conn.liveView.running || this.conn.state === ConnState.LiveViewActive) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(36)
              .height(36)
              .color('#FFFFFF')
            Text('正在取景…')
              .fontSize(13)
              .fontColor('#AAAAAA')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (!this.isOnline()) {
          Text('相机未连接')
            .fontSize(15)
            .fontColor('#AAAAAA')
            .margin({ bottom: 96 })
        } else {
          Column({ space: 8 }) {
            Text('实时取景未开启')
              .fontSize(15)
              .fontColor('#AAAAAA')
            Text('点按重试')
              .fontSize(12)
              .fontColor('#666666')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.tryStartLiveView();
          })
        }
      } else {
        Text('相机未连接')
          .fontSize(15)
          .fontColor('#AAAAAA')
          .margin({ bottom: 96 })
      }

      // 拍后回显（点击关闭；缩略图由影库 LRU 缓存持有，页面不释放）
      if (this.capturedThumb !== undefined) {
        Row() {
          Column({ space: 4 }) {
            Image(this.capturedThumb)
              .width(96)
              .height(96)
              .objectFit(ImageFit.Cover)
              .borderRadius(8)
            Text(this.capturedLabel)
              .fontSize(10)
              .fontColor('#CCCCCC')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 120 })
          }
          .padding(12)
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .onClick(() => {
          this.capturedThumb = undefined;
          this.capturedLabel = '';
        })
      }

      // 轻提示
      if (this.toastMsg !== '') {
        Text(this.toastMsg)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor('#CC000000')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .borderRadius(16)
          .margin({ bottom: 12 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '80%' })
      }
    }
    .layoutWeight(1)
    .width('100%')
  }

  /** 底部控制条：AF + 快门 */
  @Builder
  controlBar() {
    Row() {
      // AF 对焦按钮
      Stack() {
        Circle({ width: 60, height: 60 })
          .fill('#1C1C1E')
        Text('AF')
          .fontSize(15)
          .fontColor(this.canAf() ? '#FFFFFF' : '#666666')
      }
      .width(60)
      .height(60)
      .onClick(() => {
        this.doAfDrive();
      })

      // 快门按钮（外环 + 内圆，经典造型）
      if (this.busyAction) {
        LoadingProgress()
          .width(72)
          .height(72)
          .color('#FFFFFF')
      } else {
        Stack() {
          Circle({ width: 76, height: 76 })
            .fillOpacity(0)
            .stroke('#FFFFFF')
            .strokeWidth(4)
          Circle({ width: 60, height: 60 })
            .fill(this.canCapture() ? '#FFFFFF' : '#888888')
        }
        .width(76)
        .height(76)
        .onClick(() => {
          this.doCapture();
        })
      }
    }
    .width('100%')
    .padding({ top: 12, bottom: 24 })
    .justifyContent(FlexAlign.SpaceEvenly)
  }

  // ---- 交互 ----

  private onPageShown(): void {
    this.refreshProps();
    this.tryStartLiveView();
  }

  /** Ready 即自动开流（尼康不广播取景操作码属常态，不做 hasOp 门控，由响应码判定） */
  private tryStartLiveView(): void {
    if (this.conn.state !== ConnState.Ready) {
      return;
    }
    this.conn.startLiveView().catch((e: Error): void => {
      this.showToast('开启取景失败: ' + e.message);
    });
  }

  private safeStopLiveView(): void {
    if (this.conn.state !== ConnState.LiveViewActive) {
      return;
    }
    this.conn.stopLiveView().catch((e: Error): void => {
      Logger.debug(TAG, '停止取景失败: ' + e.message);
    });
  }

  private doCapture(): void {
    if (!this.canCapture()) {
      return;
    }
    this.busyAction = true;
    this.showToast('拍摄中…');
    this.conn.capture().then((): void => {
      this.showToast('已拍摄，等待相机写入…');
      this.busyAction = false;
    }).catch((e: Error): void => {
      this.showToast('拍摄失败: ' + e.message);
      this.busyAction = false;
    });
  }

  private doAfDrive(): void {
    if (!this.canAf()) {
      return;
    }
    this.busyAction = true;
    this.conn.afDrive().then((): void => {
      this.showToast('对焦完成');
      this.busyAction = false;
    }).catch((e: Error): void => {
      this.showToast('对焦失败: ' + e.message);
      this.busyAction = false;
    });
  }

  // ---- 拍摄参数（只读） ----

  private refreshProps(): void {
    this.refreshPropsTask().catch((e: Error): void => {
      Logger.debug(TAG, '刷新拍摄参数失败: ' + e.message);
    });
  }

  private async refreshPropsTask(): Promise<void> {
    const client = this.conn.getClient();
    if (client === undefined) {
      return;
    }
    for (const pv of this.props) {
      try {
        const desc: PropDescParsed = await client.getProp(pv.code);
        pv.display = formatPropValue(pv.code, desc.currentValue, desc.currentString, desc.isString);
      } catch (e) {
        pv.display = '--';
      }
    }
  }

  // ---- 拍后回显 ----

  private fetchCapturedPreview(handle: number): void {
    this.fetchCapturedPreviewTask(handle).catch((e: Error): void => {
      Logger.debug(TAG, '拉取拍摄回显失败: ' + e.message);
    });
  }

  private async fetchCapturedPreviewTask(handle: number): Promise<void> {
    const client = this.conn.getClient();
    const gallery: ObjectStore | undefined = this.conn.gallery;
    if (client === undefined || gallery === undefined) {
      return;
    }
    const info: ObjectInfoParsed = await client.getObjectInfo(handle);
    const item: ObjectItem = new ObjectItem(handle, info.storageId, info.filename, info.objectFormat,
      info.compressedSize, info.captureDate);
    if (!item.isImage && !item.isRaw && !item.isMovie) {
      // 非影像对象（附属文件等）不回显
      return;
    }
    await gallery.loadThumb(item);
    const pm = item.thumb;
    if (pm !== undefined) {
      this.capturedThumb = pm;
      this.capturedLabel = item.name;
    }
  }

  // ---- 轻提示 ----

  private showToast(msg: string): void {
    this.toastMsg = msg;
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toastMsg = '';
      this.toastTimer = -1;
    }, TOAST_DURATION_MS);
  }
}
