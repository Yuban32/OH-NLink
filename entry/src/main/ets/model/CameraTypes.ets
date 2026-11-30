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
