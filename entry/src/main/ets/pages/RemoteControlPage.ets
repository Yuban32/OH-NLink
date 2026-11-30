import { mediaquery } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { ObjectStore } from '../core/camera/ObjectStore';
import { ObjectInfoParsed, PropDescParsed } from '../core/ptp/Datasets';
import { NikonEvents, NikonOps } from '../core/ptp/NikonVendor';
import { PtpEventCode, PtpPropCode } from '../core/ptp/PtpConstants';
import { PtpEvent } from '../core/ptp/PtpSession';
import { ConnState, ObjectItem, PropValue } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';
import { FLOATING_BAR_CLEARANCE } from './ConnStateUi';

const TAG: string = 'ShootTab';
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
 * 遥控拍摄页签（docs/02 第 5 节，页签 0 已连接态）：
 * - 取景流大图（绑定 LiveViewEngine.currentFrame），点按取景区域触发 AfDrive
 * - 快门 + AF 控制；拍后回显（ObjectAdded 事件 → GetThumb）
 * - 顶部参数只读条：光圈/快门/ISO/EV（GetDevicePropDesc，只读）
 * - 生命周期：页签可见性经 @Param isTabActive + @Monitor 门控——
 *   离开页签/页签非激活停流（EndLiveView），激活且 Ready 自动开流
 * - 横屏全屏沉浸式（mediaquery 旋转监听）：取景铺满、参数条浮顶、控件浮底
 */
@ComponentV2
export struct ShootTab {
  conn: CameraConnection = CameraConnection.getInstance();
  /** 页签 0 是否激活（Index 传入；TabContent 条件渲染可能在非激活时挂载，须防后台偷跑取景流） */
  @Param isTabActive: boolean = true;
  @Local busyAction: boolean = false;
  @Local toastMsg: string = '';
  @Local capturedThumb: image.PixelMap | undefined = undefined;
  @Local capturedLabel: string = '';
  @Local isLandscape: boolean = false;
  props: Array<PropValue> = [
    new PropValue(PtpPropCode.F_NUMBER, '光圈'),
    new PropValue(PtpPropCode.EXPOSURE_TIME, '快门'),
    new PropValue(PtpPropCode.EXPOSURE_INDEX, 'ISO'),
    new PropValue(PtpPropCode.EXPOSURE_BIAS, 'EV')
  ];
  private toastTimer: number = -1;
  private orientationListener: mediaquery.MediaQueryListener =
    mediaquery.matchMediaSync('(orientation: landscape)');

  private readonly onOrientationChange = (result: mediaquery.MediaQueryResult): void => {
    this.isLandscape = result.matches;
  };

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
    // 注意：CameraConnection 事件监听为单槽位，页面存活期间注册，销毁时注销
    Logger.debug(TAG, 'ShootTab 挂载，isTabActive=' + this.isTabActive + '，状态 ' + this.conn.state);
    this.conn.registerCameraEventListener(this.onCameraEvent);
    this.isLandscape = this.orientationListener.matches;
    this.orientationListener.on('change', this.onOrientationChange);
    if (this.isTabActive) {
      this.refreshProps();
      this.tryStartLiveView();
    }
  }

  aboutToDisappear(): void {
    Logger.debug(TAG, 'ShootTab 卸载，状态 ' + this.conn.state);
    this.conn.unregisterCameraEventListener(this.onCameraEvent);
    this.orientationListener.off('change', this.onOrientationChange);
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    this.safeStopLiveView();
  }

  /** 页签激活状态变化：激活开流（Ready 时），失活停流 */
  @Monitor('isTabActive')
  onTabActiveChange(monitor: IMonitor): void {
    Logger.debug(TAG, 'isTabActive 变化: ' + this.isTabActive + '，状态 ' + this.conn.state);
    if (this.isTabActive) {
      this.refreshProps();
      this.tryStartLiveView();
    } else {
      this.safeStopLiveView();
    }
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
    if (this.isLandscape) {
      // 横屏全屏沉浸：取景铺满，参数条浮顶，控件浮底，互不遮挡
      Stack({ alignContent: Alignment.Bottom }) {
        this.liveContent()
        this.capturedOverlay(false)
        this.toastOverlay(FLOATING_BAR_CLEARANCE + 12)
        this.paramBarOverlay()
        this.controlsOverlay()
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
    } else {
      // 竖屏：参数条 / 取景区 / 控制条纵向排列
      Column() {
        this.paramBarPortrait()
        Stack({ alignContent: Alignment.Bottom }) {
          this.liveContent()
          this.capturedOverlay(true)
          this.toastOverlay(12)
        }
        .layoutWeight(1)
        .width('100%')
        this.controlsBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
    }
  }

  /** 顶部参数只读条内容（光圈/快门/ISO/EV） */
  @Builder
  paramsItems() {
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

  /** 竖屏参数条（常规流式布局） */
  @Builder
  paramBarPortrait() {
    Row() {
      this.paramsItems()
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  /** 横屏参数条浮层（半透明底，吸顶） */
  @Builder
  paramBarOverlay() {
    Row() {
      this.paramsItems()
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .backgroundColor('#66000000')
    .position({ x: 0, y: 0 })
  }

  /** 取景内容：画面 / 加载 / 离线 / 重试（横竖屏共用，填满所在容器） */
  @Builder
  liveContent() {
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
  }

  /** 拍后回显（点击关闭；缩略图由影库 LRU 缓存持有，页面不释放）；横屏置左下避开控件 */
  @Builder
  capturedOverlay(alignEnd: boolean) {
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
      .justifyContent(alignEnd ? FlexAlign.End : FlexAlign.Start)
      .onClick(() => {
        this.capturedThumb = undefined;
        this.capturedLabel = '';
      })
    }
  }

  /** 轻提示（底部居中，横屏抬升避开悬浮控件） */
  @Builder
  toastOverlay(bottomMargin: number) {
    if (this.toastMsg !== '') {
      Text(this.toastMsg)
        .fontSize(13)
        .fontColor('#FFFFFF')
        .backgroundColor('#CC000000')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        .borderRadius(16)
        .margin({ bottom: bottomMargin })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '80%' })
    }
  }

  /** AF 对焦按钮 */
  @Builder
  afControl() {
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
  }

  /** 快门按钮（外环 + 内圆，经典造型） */
  @Builder
  shutterControl() {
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

  /** 竖屏底部控制条：AF + 快门（SpaceEvenly） */
  @Builder
  controlsBar() {
    Row() {
      this.afControl()
      this.shutterControl()
    }
    .width('100%')
    .padding({ top: 12, bottom: FLOATING_BAR_CLEARANCE })
    .justifyContent(FlexAlign.SpaceEvenly)
  }

  /** 横屏底部控制浮层：AF + 快门靠右下 */
  @Builder
  controlsOverlay() {
    Row({ space: 24 }) {
      this.afControl()
      this.shutterControl()
    }
    .width('100%')
    .padding({ top: 12, bottom: FLOATING_BAR_CLEARANCE, right: 36 })
    .justifyContent(FlexAlign.End)
  }

  // ---- 交互 ----

  /** Ready 即自动开流（尼康不广播取景操作码属常态，不做 hasOp 门控，由响应码判定） */
  private tryStartLiveView(): void {
    if (this.conn.state !== ConnState.Ready) {
      Logger.debug(TAG, 'tryStartLiveView 跳过：状态 ' + this.conn.state);
      return;
    }
    Logger.debug(TAG, 'tryStartLiveView 调用 0x9201');
    this.conn.startLiveView().catch((e: Error): void => {
      this.showToast('开启取景失败: ' + e.message);
    });
  }

  private safeStopLiveView(): void {
    if (this.conn.state !== ConnState.LiveViewActive) {
      return;
    }
    Logger.debug(TAG, 'safeStopLiveView 调用 0x9202');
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
