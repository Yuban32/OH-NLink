import { image } from '@kit.ImageKit';

/** 连接状态机状态 */
export enum ConnState {
  Idle = 0,
  WaitingWifi = 1,
  Probing = 2,
  Handshaking = 3,
  Ready = 4,
  LiveViewActive = 5,
  Reconnecting = 6,
  Error = 7
}

/** 传输层类型 */
export enum DownloadState {
  NotStarted = 0,
  Downloading = 1,
  Completed = 2,
  Failed = 3,
  Cancelled = 4
}

/** 大图预览质量档位（低=缩略图秒开；中/高=下载原图降采样解码；原图=全分辨率） */
export enum PreviewQuality {
  LOW = 0,
  MEDIUM = 1,
  HIGH = 2,
  ORIGINAL = 3
}

/** 相机连接目标（IP + 端口） */
export class CameraTarget {
  host: string = '';
  port: number = 15740;

  constructor(host: string, port: number) {
    this.host = host;
    this.port = port;
  }
}

/** 相机信息（GetDeviceInfo 解析结果 + 运行时属性） */
@ObservedV2
export class CameraInfoModel {
  @Trace manufacturer: string = '';
  @Trace model: string = '';
  @Trace deviceVersion: string = '';
  @Trace serialNumber: string = '';
  @Trace batteryPercent: number = -1;
  /** 相机状态行（spec sidebar-tabs-camera-status）：对焦模式文本（相机上报直显，查询失败 '--'） */
  @Trace focusModeText: string = '--';
  /** 相机状态行：白平衡文本（相机上报直显，查询失败 '--'） */
  @Trace whiteBalanceText: string = '--';
  /** 状态行焦段文本（Rev.4：FocalLength 0x5008 整数 mm 直显，单位待真机标定 docs/03） */
  @Trace focalLengthText: string = '--';
  @Trace storageTotal: number = 0;
  @Trace storageFree: number = 0;
  @Trace operationsSupported: Array<number> = [];
  @Trace propsSupported: Array<number> = [];
}

/** 影库对象条目 */
@ObservedV2
export class ObjectItem {
  readonly handle: number;
  readonly storageId: number;
  readonly name: string;
  readonly format: number;
  readonly size: number;
  readonly captureDate: string;
  readonly isRaw: boolean;
  readonly isMovie: boolean;
  readonly isImage: boolean;
  @Trace thumb: image.PixelMap | undefined = undefined;
  @Trace selected: boolean = false;
  @Trace downloadState: DownloadState = DownloadState.NotStarted;
  @Trace downloadProgress: number = 0;

  constructor(handle: number, storageId: number, name: string, format: number, size: number, captureDate: string) {
    this.handle = handle;
    this.storageId = storageId;
    this.name = name;
    this.format = format;
    this.size = size;
    this.captureDate = captureDate;
    const lower = name.toLowerCase();
    this.isRaw = lower.endsWith('.nef') || lower.endsWith('.raw');
    this.isMovie = lower.endsWith('.mov') || lower.endsWith('.mp4');
    this.isImage = lower.endsWith('.jpg') || lower.endsWith('.jpeg');
  }
}

/** 遥控页顶部参数只读条目 */
@ObservedV2
export class PropValue {
  @Trace code: number = 0;
  @Trace label: string = '';
  @Trace display: string = '--';

  constructor(code: number, label: string) {
    this.code = code;
    this.label = label;
  }
}
