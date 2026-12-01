import { sensor } from '@kit.SensorServiceKit';
import { image } from '@kit.ImageKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { LiveViewEngine } from '../core/camera/LiveViewEngine';
import { ObjectStore } from '../core/camera/ObjectStore';
import { ObjectInfoParsed, PropDescParsed } from '../core/ptp/Datasets';
import { NikonEvents, NikonOps } from '../core/ptp/NikonVendor';
import { PtpEventCode, PtpPropCode } from '../core/ptp/PtpConstants';
import { PtpEvent } from '../core/ptp/PtpSession';
import { ConnState, ObjectItem, PropValue } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';
import { ShutterTable } from '../core/util/ShutterTable';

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
      // 标称档吸附：1/3200 档实测 3（0.30ms）直除会显示 1/3333（BUG2），
      // 改经 ShutterTable 按尼康 1/3 档阶梯吸附显示标称值
      return ShutterTable.format(value * 0.1);
    case PtpPropCode.EXPOSURE_INDEX:
      if (value <= 0) {
        return '--';
      }
      // 仅数值（title 已是 ISO，前缀已去，2026-12-01 用户反馈）
      return value.toString();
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

/** 数值转十六进制文本（未知厂商私有值兜底显示，便于真机标定与上报，Bug 1） */
function hexOf(value: number): string {
  return '0x' + value.toString(16).toUpperCase();
}

/** 枚举值列表转十六进制串（诊断日志用） */
function hexList(values: Array<number>): string {
  const parts: Array<string> = [];
  for (const v of values) {
    parts.push(hexOf(v));
  }
  return parts.join(',');
}

/** 对焦模式文本：PTP 标准（1=手动/2=自动/3=微距自动）+ 尼康私有段 0x8010/0x8011/0x8012（AF-S/AF-C/AF-A；真机 Z50II 上报 0x8012，BUG5-7） */
function focusModeTextOf(value: number): string {
  switch (value) {
    case 1:
      return '手动对焦';
    case 2:
      return '自动对焦';
    case 3:
      return '微距自动';
    case 0x8010:
      return 'AF-S';
    case 0x8011:
      return 'AF-C';
    case 0x8012:
      return 'AF-A';
    default:
      return hexOf(value);
  }
}

/**
 * 白平衡文本：PTP 标准枚举 + 尼康私有段（对齐 gphoto2 ptp.h PTP_NIKON_WB_* 0x8010-0x8018），
 * 文案对齐尼康 Z 系中文菜单（Daylight=晴天、Shade=背阴，BUG8）；真机 Z50II 标准段上报 2=自动
 */
function whiteBalanceTextOf(value: number): string {
  switch (value) {
    case 1:
      return '手动';
    case 2:
      return '自动';
    case 3:
      return '单次自动';
    case 4:
      return '晴天';
    case 5:
      return '荧光灯';
    case 6:
      return '白炽灯';
    case 7:
      return '闪光灯';
    case 8:
      return '阴天';
    case 9:
      return '背阴';
    case 0x8010:
      return '自动';
    case 0x8011:
      return '白炽灯';
    case 0x8012:
      return '荧光灯';
    case 0x8013:
      return '晴天';
    case 0x8014:
      return '闪光灯';
    case 0x8015:
      return '阴天';
    case 0x8016:
      return '背阴';
    case 0x8017:
      return '选择色温';
    case 0x8018:
      return '手动预设';
    default:
      return hexOf(value);
  }
}

/**
 * 遥控拍摄页（docs/02 第 5 节，已连接态主页；Rev.4 仿华为相机重构）：
 * - 窗口恒竖屏（module.json5 锁定），加速度传感器检测设备横置：
 *   竖屏单列（参数条/取景区/状态行/控制行）；横置时三栏 Row 在竖屏
 *   窗口内旋转 ±90° 绘制（左参数纵栏 | 中央取景器 | 右芯片纵栏 +
 *   右缘控制纵列：设置顶/快门中/影库底），文字图标横置正向可读
 * - 取景流大图（绑定 LiveViewEngine.currentFrame），点按取景区域触发 AfDrive
 * - 控制行：快门居中，左=影库缩略图入口（最新一张，push Gallery），
 *   右=设置齿轮（push Settings）；进子页先停取景流，返回（onPop）恢复
 * - 状态行四芯片：[焦段][对焦][白平衡][电量]（0x5008/0x500A/0x5005/0x5001）
 * - 顶部参数只读条：光圈/快门/ISO/EV（GetDevicePropDesc，只读）
 * - 拍后回显（ObjectAdded 事件 → GetThumb）+ 入口缩略图自动更新（拍完即见）
 */
@ComponentV2
export struct ShootTab {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local busyAction: boolean = false;
  @Local toastMsg: string = '';
  @Local capturedThumb: image.PixelMap | undefined = undefined;
  @Local capturedLabel: string = '';
  /** 影库入口缩略图（最新一张；空库/未加载时显示占位图标） */
  @Local entryThumb: image.PixelMap | undefined = undefined;
  /** 设备旋转角（加速度传感器检测）：0 竖屏 / 90 逆时针横置 / 270 顺时针横置；窗口恒竖屏，横屏布局应用内旋转绘制 */
  @Local rotationAngle: number = 0;
  /** 当前取景帧（Bug 5：Computed 单表达式原子判空，liveView 置空与 UI 更新竞态下不解引用 undefined） */
  @Computed
  get liveFrame(): image.PixelMap | undefined {
    const lv: LiveViewEngine | undefined = this.conn.liveView;
    return lv === undefined ? undefined : lv.currentFrame;
  }
  /** 取景进行中（引擎运行中，或连接处于取景态） */
  @Computed
  get liveViewActive(): boolean {
    const lv: LiveViewEngine | undefined = this.conn.liveView;
    return (lv !== undefined && lv.running) || this.conn.state === ConnState.LiveViewActive;
  }
  props: Array<PropValue> = [
    new PropValue(PtpPropCode.F_NUMBER, '光圈'),
    new PropValue(PtpPropCode.EXPOSURE_TIME, '快门'),
    new PropValue(PtpPropCode.EXPOSURE_INDEX, 'ISO'),
    new PropValue(PtpPropCode.EXPOSURE_BIAS, 'EV')
  ];
  private toastTimer: number = -1;
  /** 传感器方向检测防抖暂存（连续 2 次一致才切换） */
  private pendingAngle: number = -1;
  private pendingCount: number = 0;
  /** 内容区（安全区）尺寸（Length，onAreaChange 实测 vp 值；横屏旋转容器宽高互换基准） */
  @Local contentWidth: Length = 0;
  @Local contentHeight: Length = 0;
  private sensorSubscribed: boolean = false;
  /**
   * 加速度回调（"轴朝上读 +g"约定）：|x|>|y| 且 >5 → 横置，x>0=逆时针
   * 横置（顶边朝左）→ 90，x<0 → 270；|y| 主导 → 竖屏 0；平放不切换。
   * 5Hz 回调仅轻量比较，rotationAngle 仅变化时赋值避免重渲染。
   */
  private readonly onAccelerometer = (data: sensor.AccelerometerResponse): void => {
    const x: number = data.x;
    const y: number = data.y;
    let candidate: number = this.rotationAngle;
    if (Math.abs(x) > Math.abs(y) && Math.abs(x) > 5) {
      candidate = x > 0 ? 90 : 270;
    } else if (Math.abs(y) > Math.abs(x) && Math.abs(y) > 5) {
      candidate = 0;
    }
    if (candidate === this.pendingAngle) {
      this.pendingCount++;
    } else {
      this.pendingAngle = candidate;
      this.pendingCount = 1;
    }
    if (this.pendingCount >= 2 && this.rotationAngle !== candidate) {
      this.rotationAngle = candidate;
      Logger.info(TAG, '设备方向切换 angle=' + candidate);
    }
  };

  private readonly onCameraEvent = (ev: PtpEvent): void => {
    if (ev.eventCode === PtpEventCode.CAPTURE_COMPLETE ||
      ev.eventCode === NikonEvents.CAPTURE_COMPLETE_REC_IN_SDRAM) {
      this.showToast('拍摄完成');
    } else if (ev.eventCode === PtpEventCode.DEVICE_PROP_CHANGED) {
      this.refreshProps();
      this.refreshCameraStatus();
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
    Logger.debug(TAG, 'ShootTab 挂载，状态 ' + this.conn.state);
    this.conn.registerCameraEventListener(this.onCameraEvent);
    this.refreshProps();
    this.refreshCameraStatus();
    this.refreshEntryThumb();
    this.tryStartLiveView();
    this.subscribeOrientation();
  }

  aboutToDisappear(): void {
    Logger.debug(TAG, 'ShootTab 卸载，状态 ' + this.conn.state);
    this.conn.unregisterCameraEventListener(this.onCameraEvent);
    this.unsubscribeOrientation();
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    this.safeStopLiveView();
  }

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  /** 订阅加速度传感器（200ms；权限缺失/能力不支持时降级恒竖屏，不崩） */
  private subscribeOrientation(): void {
    try {
      sensor.on(sensor.SensorId.ACCELEROMETER, this.onAccelerometer, { interval: 200000000 });
      this.sensorSubscribed = true;
    } catch (e) {
      Logger.warn(TAG, '加速度传感器订阅失败，保持竖屏：' + Logger.errText(e));
    }
  }

  /** 注销加速度传感器（与订阅成对出现） */
  private unsubscribeOrientation(): void {
    if (!this.sensorSubscribed) {
      return;
    }
    try {
      sensor.off(sensor.SensorId.ACCELEROMETER, this.onAccelerometer);
    } catch (e) {
      Logger.warn(TAG, '加速度传感器注销失败：' + Logger.errText(e));
    }
    this.sensorSubscribed = false;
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
    // 窗口恒竖屏；传感器检测横置时三栏布局在竖屏窗口内旋转 ±90° 绘制。
    // 沉浸式背景层（Stack 首子）：黑色 expandSafeArea 延伸至状态栏/手势条之下，
    // 全屏黑底；横竖屏内容层均只占安全区 → 背景沉浸、内容不被顶部/底部安全区盖住。
    // 旋转容器 Stack 显式铺满内容区（安全区）；onAreaChange 实测内容区尺寸，
    // 旋转包裹层按内容区尺寸互换取宽高（而非整窗）：旋转后长轴两端恰好
    // 止于状态栏下沿与手势条上沿
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      if (this.rotationAngle !== 0) {
        Stack({ alignContent: Alignment.Center }) {
          Column() {
            this.landscapeLayout()
          }
          .width(this.contentHeight)
          .height(this.contentWidth)
          .rotate({ angle: this.rotationAngle })
        }
        .width('100%')
        .height('100%')
        .onAreaChange((oldArea: Area, newArea: Area) => {
          this.contentWidth = newArea.width;
          this.contentHeight = newArea.height;
        })
      } else {
        this.portraitLayout()
      }
    }
    .width('100%')
    .height('100%')
  }

  /** 竖屏布局（Rev.4 基准原样保持）：参数条 / 取景区 / 状态行 / 控制行 */
  @Builder
  portraitLayout() {
    Column() {
      this.paramBar()
      Stack({ alignContent: Alignment.Bottom }) {
        this.liveContent()
        this.capturedOverlay()
        this.toastOverlay()
      }
      .layoutWeight(1)
      .width('100%')
      this.statusRow()
      this.controlsBar()
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }

  /** 横屏布局（用户规格）：左参数纵栏 | 中央取景器 | 右芯片纵栏 + 右缘控制纵列（设置顶/快门中/影库底） */
  @Builder
  landscapeLayout() {
    Row() {
      // 左参数纵栏：光圈/快门/ISO/EV 纵排，垂直居中，title/content 沿栏中线居中
      Column() {
        this.paramsRailItems()
      }
      .width(96)
      .height('100%')
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)

      // 中央取景器：复用取景三件套（liveContent 含 Bug 5 修复的 @Computed 判空）
      Stack({ alignContent: Alignment.Bottom }) {
        this.liveContent()
        this.capturedOverlay()
        this.toastOverlay()
      }
      .layoutWeight(1)
      .height('100%')

      // 右侧状态芯片纵栏：焦段/对焦/白平衡/电量，垂直居中（height 100% 防 Row 默认垂直居中）
      Column({ space: 10 }) {
        this.focalChip()
        this.focusChip()
        this.wbChip()
        this.batteryChip()
      }
      .height('100%')
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)

      // 右缘控制纵列：设置齿轮顶 / 快门正中 / 影库底（SpaceBetween）
      Column() {
        this.gearButton()
        this.shutterControl()
        this.entryButton()
      }
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(HorizontalAlign.Center)
      .height('100%')
      .padding({ top: 12, bottom: 12, right: 12 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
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

  /** 顶部参数只读条（横竖屏共用，四项 layoutWeight 均分铺开） */
  @Builder
  paramBar() {
    Row() {
      this.paramsItems()
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  /** 横屏左参数纵栏项（横屏专用：无 layoutWeight、title/content 居中；项体与 paramsItems 刻意重复，遵守无参 @Builder 纪律） */
  @Builder
  paramsRailItems() {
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
      .alignItems(HorizontalAlign.Center)
    }, (pv: PropValue) => pv.code.toString())
  }

  /** 取景内容：画面 / 加载 / 离线 / 重试（横竖屏共用，填满所在容器）；
   * 扁平 if/else-if 单条件链 + @Computed 原子判空（Bug 5：原外层判空与内层
   * currentFrame 读取分属两个更新单元，断连置空落在其间 → jscrash） */
  @Builder
  liveContent() {
    if (this.liveFrame !== undefined) {
      Image(this.liveFrame)
        .objectFit(ImageFit.Contain)
        .width('100%')
        .height('100%')
        .onClick(() => {
          this.doAfDrive();
        })
    } else if (this.liveViewActive) {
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
        .margin({ bottom: 12 })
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
  }

  /** 拍后回显（点击关闭；缩略图由影库 LRU 缓存持有，页面不释放；取景区右下） */
  @Builder
  capturedOverlay() {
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
  }

  /** 轻提示（取景区底部，margin 12；体内直读 @Local 保持响应） */
  @Builder
  toastOverlay() {
    if (this.toastMsg !== '') {
      Text(this.toastMsg)
        .fontSize(13)
        .fontColor('#FFFFFF')
        .backgroundColor('#CC000000')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        .borderRadius(16)
        .margin({ bottom: 12 })
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '80%' })
    }
  }

  /** 焦段芯片（0x5008） */
  @Builder
  focalChip() {
    Text(this.conn.cameraInfo.focalLengthText)
      .fontSize(12)
      .fontColor('#FFFFFF')
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor('#66000000')
      .borderRadius(14)
  }

  /** 对焦模式芯片（0x500A） */
  @Builder
  focusChip() {
    Text(this.conn.cameraInfo.focusModeText)
      .fontSize(12)
      .fontColor('#FFFFFF')
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor('#66000000')
      .borderRadius(14)
  }

  /** 白平衡芯片（0x5005） */
  @Builder
  wbChip() {
    Text(this.conn.cameraInfo.whiteBalanceText)
      .fontSize(12)
      .fontColor('#FFFFFF')
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor('#66000000')
      .borderRadius(14)
  }

  /** 电量芯片（0x5001）：图标 + 百分比 */
  @Builder
  batteryChip() {
    Row({ space: 4 }) {
      SymbolGlyph(this.batterySymbolOf())
        .fontSize(16)
        .fontColor(['#FFFFFF'])
      Text(this.batteryTextOf())
        .fontSize(12)
        .fontColor('#FFFFFF')
    }
    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
    .backgroundColor('#66000000')
    .borderRadius(14)
    .alignItems(VerticalAlign.Center)
  }

  /** 相机状态行（竖屏）：[焦段][对焦][白平衡][电量] 四芯片横向居中（FR-011）；横屏改用芯片纵栏（见 landscapeLayout） */
  @Builder
  statusRow() {
    Row({ space: 8 }) {
      this.focalChip()
      this.focusChip()
      this.wbChip()
      this.batteryChip()
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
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

  /** 控制行（仿华为相机，竖屏）：快门居中，左=影库缩略图入口，右=设置齿轮；左右 44+40 对称保持快门水平居中（边距由容器承接，按钮本体无边距供横屏复用） */
  @Builder
  controlsBar() {
    Row() {
      Column() {
        this.entryButton()
      }
      .margin({ right: 40 })
      this.shutterControl()
      Column() {
        this.gearButton()
      }
      .margin({ left: 40 })
    }
    .width('100%')
    .padding({ top: 12, bottom: 40 })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
  }

  /** 影库入口：最新一张缩略图（空库/加载失败占位图片图标），点击推入影库页 */
  @Builder
  entryButton() {
    Stack() {
      if (this.entryThumb !== undefined) {
        Image(this.entryThumb)
          .width(44)
          .height(44)
          .objectFit(ImageFit.Cover)
          .borderRadius(8)
          .clip(true)
      } else {
        SymbolGlyph($r('sys.symbol.picture'))
          .fontSize(26)
          .fontColor(['#FFFFFF'])
      }
    }
    .width(44)
    .height(44)
    .onClick(() => {
      this.openGallery();
    })
  }

  /** 设置入口：齿轮图标，点击推入设置页 */
  @Builder
  gearButton() {
    SymbolGlyph($r('sys.symbol.gearshape'))
      .fontSize(26)
      .fontColor(['#FFFFFF'])
      .width(44)
      .height(44)
      .onClick(() => {
        this.openSettings();
      })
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

  // ---- 页面导航（Rev.4：去页签，影库/设置经 Navigation 压栈） ----

  /** 推入影库页：先停取景流（华为相机同款行为），返回时恢复并刷新入口缩略图 */
  private openGallery(): void {
    if (this.conn.navStack.size() > 0) {
      return; // 防连点双推（影库/设置页已在栈上）
    }
    this.safeStopLiveView();
    Logger.debug(TAG, '推入影库页');
    this.conn.navStack.pushPathByName('Gallery', '', (popInfo: PopInfo): void => {
      Logger.debug(TAG, '影库页返回，恢复取景');
      this.refreshEntryThumb();
      this.tryStartLiveView();
    });
  }

  /** 推入设置页：先停取景流，返回时恢复取景 */
  private openSettings(): void {
    if (this.conn.navStack.size() > 0) {
      return;
    }
    this.safeStopLiveView();
    Logger.debug(TAG, '推入设置页');
    this.conn.navStack.pushPathByName('Settings', '', (popInfo: PopInfo): void => {
      Logger.debug(TAG, '设置页返回，恢复取景');
      this.tryStartLiveView();
    });
  }

  // ---- 影库入口缩略图（默认最新一张） ----

  private refreshEntryThumb(): void {
    this.refreshEntryThumbTask().catch((e: Error): void => {
      Logger.debug(TAG, '刷新影库入口缩略图失败: ' + Logger.errText(e));
    });
  }

  private async refreshEntryThumbTask(): Promise<void> {
    const gallery: ObjectStore | undefined = this.conn.gallery;
    if (gallery === undefined) {
      this.entryThumb = undefined;
      return;
    }
    if (gallery.items.length > 0) {
      // 影库已加载：items 新→旧，取最新一张；经 loadThumb 走 LRU（命中零成本，
      // 被淘汰则重取，规避 item.thumb 悬空引用）
      const first: ObjectItem = gallery.items[0];
      await gallery.loadThumb(first);
      this.entryThumb = first.thumb;
      return;
    }
    // 影库未加载：最大句柄启发（尼康句柄随创建单调递增≈最新），仅 3~4 个事务
    // 拿候选→GetObjectInfo 确认影像→GetThumb；避免整库 N+1 拉取阻塞取景
    const client = this.conn.getClient();
    if (client === undefined) {
      return;
    }
    const ids: Array<number> = await client.getStorageIds();
    let maxHandle: number = 0;
    for (const sid of ids) {
      const list: Array<number> = await client.getObjectHandles(sid);
      for (const h of list) {
        if (h > maxHandle) {
          maxHandle = h;
        }
      }
    }
    if (maxHandle === 0) {
      return; // 空卡：保持占位图标
    }
    const info: ObjectInfoParsed = await client.getObjectInfo(maxHandle);
    const item: ObjectItem = new ObjectItem(maxHandle, info.storageId, info.filename,
      info.objectFormat, info.compressedSize, info.captureDate);
    if (!item.isImage && !item.isRaw && !item.isMovie) {
      return; // 最新对象非影像（附属文件等）：保持占位图标
    }
    await gallery.loadThumb(item);
    this.entryThumb = item.thumb;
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
        if (pv.code === PtpPropCode.EXPOSURE_INDEX) {
          // Auto ISO 时相机仅报基础值（真机 ISO 100 固定，docs/03 记录 #2）：留枚举日志待下次真机标定 Auto 检测
          Logger.debug(TAG, 'ISO desc: current=' + desc.currentValue + ' enum=[' + desc.enumValues.join(',') + ']');
        }
        if (pv.code === PtpPropCode.EXPOSURE_TIME) {
          // 快门原始值日志（0.1ms 单位）：真机校准标称吸附表用（BUG2）
          Logger.debug(TAG, '快门 desc: current=' + desc.currentValue + ' enum=[' + desc.enumValues.join(',') + ']');
        }
        pv.display = formatPropValue(pv.code, desc.currentValue, desc.currentString, desc.isString);
      } catch (e) {
        pv.display = '--';
      }
    }
  }

  // ---- 相机状态行（US3，FR-011/012/013/014） ----

  /** 状态行数据链：对焦/白平衡/电量三属性并行查询，单属性失败单独 catch 降级 '--'/-1 不影响其余 */
  private refreshCameraStatus(): void {
    this.refreshCameraStatusTask().catch((e: Error): void => {
      Logger.debug(TAG, '刷新相机状态行失败: ' + Logger.errText(e));
    });
  }

  private async refreshCameraStatusTask(): Promise<void> {
    const client = this.conn.getClient();
    if (client === undefined) {
      return;
    }
    client.getProp(PtpPropCode.FOCAL_LENGTH).then((desc: PropDescParsed): void => {
      Logger.debug(TAG, '焦距 desc: current=' + desc.currentValue + ' enum=[' + desc.enumValues.join(',') + ']');
      this.conn.cameraInfo.focalLengthText = this.focalLengthTextOf(desc);
    }).catch((e: Error): void => {
      Logger.debug(TAG, '查询焦距失败: ' + Logger.errText(e));
      this.conn.cameraInfo.focalLengthText = '--';
    });
    client.getProp(PtpPropCode.FOCUS_MODE).then((desc: PropDescParsed): void => {
      Logger.debug(TAG, '对焦模式 desc: current=' + hexOf(desc.currentValue) + ' enum=[' + hexList(desc.enumValues) + ']');
      Logger.debug(TAG, '对焦 desc: current=' + desc.currentValue + ' enum=[' + desc.enumValues.join(',') + ']');
      this.conn.cameraInfo.focusModeText = this.propTextOf(PtpPropCode.FOCUS_MODE, desc);
    }).catch((e: Error): void => {
      Logger.debug(TAG, '查询对焦模式失败: ' + Logger.errText(e));
      this.conn.cameraInfo.focusModeText = '--';
    });
    client.getProp(PtpPropCode.WHITE_BALANCE).then((desc: PropDescParsed): void => {
      Logger.debug(TAG, '白平衡 desc: current=' + desc.currentValue + ' enum=[' + desc.enumValues.join(',') + ']');
      this.conn.cameraInfo.whiteBalanceText = this.propTextOf(PtpPropCode.WHITE_BALANCE, desc);
    }).catch((e: Error): void => {
      Logger.debug(TAG, '查询白平衡失败: ' + Logger.errText(e));
      this.conn.cameraInfo.whiteBalanceText = '--';
    });
    client.getBatteryLevel().then((level: number): void => {
      this.conn.cameraInfo.batteryPercent = (level >= 0 && level <= 100) ? level : -1;
    }).catch((e: Error): void => {
      Logger.debug(TAG, '查询电量失败: ' + Logger.errText(e));
      this.conn.cameraInfo.batteryPercent = -1;
    });
  }

  /** 属性当前值转文本：STR 取 currentString（空置 '--'）；数值按属性映射标准枚举（对焦/白平衡），未知厂商值十六进制兜底（FR-014 修订，Bug 1） */
  private propTextOf(code: number, desc: PropDescParsed): string {
    if (desc.isString) {
      const text: string = desc.currentString.trim();
      return text === '' ? '--' : text;
    }
    if (code === PtpPropCode.FOCUS_MODE) {
      return focusModeTextOf(desc.currentValue);
    }
    if (code === PtpPropCode.WHITE_BALANCE) {
      return whiteBalanceTextOf(desc.currentValue);
    }
    return desc.currentValue.toString();
  }

  /** 焦段文本：STR 取 currentString（空置 '--'）；数值单位 0.01mm（真机 Z50II 16-50 套头实测 1600=16mm，BUG4），÷100 一位小数显示 */
  private focalLengthTextOf(desc: PropDescParsed): string {
    if (desc.isString) {
      const text: string = desc.currentString.trim();
      return text === '' ? '--' : text;
    }
    if (desc.currentValue <= 0) {
      return '--';
    }
    const mm: number = desc.currentValue / 100;
    return Math.round(mm * 10) / 10 + 'mm';
  }

  /** 电量图标分档映射（battery_5..100percent 十档；未知/越界回落 battery） */
  private batterySymbolOf(): Resource {
    const level: number = this.conn.cameraInfo.batteryPercent;
    if (level < 0 || level > 100) {
      return $r('sys.symbol.battery');
    }
    if (level >= 95) {
      return $r('sys.symbol.battery_100percent');
    }
    if (level >= 85) {
      return $r('sys.symbol.battery_90percent');
    }
    if (level >= 75) {
      return $r('sys.symbol.battery_80percent');
    }
    if (level >= 65) {
      return $r('sys.symbol.battery_70percent');
    }
    if (level >= 55) {
      return $r('sys.symbol.battery_60percent');
    }
    if (level >= 45) {
      return $r('sys.symbol.battery_50percent');
    }
    if (level >= 35) {
      return $r('sys.symbol.battery_40percent');
    }
    if (level >= 25) {
      return $r('sys.symbol.battery_30percent');
    }
    if (level >= 15) {
      return $r('sys.symbol.battery_20percent');
    }
    if (level >= 5) {
      return $r('sys.symbol.battery_10percent');
    }
    return $r('sys.symbol.battery_5percent');
  }

  /** 电量百分比文本（0-100 外 '--'） */
  private batteryTextOf(): string {
    const level: number = this.conn.cameraInfo.batteryPercent;
    if (level >= 0 && level <= 100) {
      return level + '%';
    }
    return '--';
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
      // 新照片插到影库队头（items 新→旧），入口缩略图随之更新（仿华为相机"拍完即见"）；
      // unshift 只改数组不通知 GalleryDataSource，影库页如在栈上则下次 loadList 重建
      if (gallery.items.length === 0 || gallery.items[0].handle !== item.handle) {
        gallery.items.unshift(item);
      }
      this.refreshEntryThumb();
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
