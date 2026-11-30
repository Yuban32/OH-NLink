import { CameraTarget } from '../../model/CameraTypes';

/** 传输层类型 */
export enum TransportKind {
  WIFI = 0,
  USB = 1
}

/**
 * 相机传输层抽象（docs/02 第 3 节）。
 * PTP/IP 使用双通道：命令通道（InitCommandRequest / OperationRequest / 数据与响应）
 * 与事件通道（InitEventRequest / Event）。Phase 2 增加 UsbTransport 时上层协议栈不动。
 */
export interface ICameraTransport {
  readonly kind: TransportKind;

  /** 建立命令通道连接 */
  connect(target: CameraTarget): Promise<void>;

  /** 建立事件通道连接（命令通道已连接后调用） */
  openEventChannel(): Promise<void>;

  /** 经命令通道发送 */
  send(data: ArrayBuffer): Promise<void>;

  /** 经事件通道发送 */
  sendEvent(data: ArrayBuffer): Promise<void>;

  /** 注册命令通道数据回调（已按帧切分） */
  onData(cb: (data: ArrayBuffer) => void): void;

  /** 注册事件通道数据回调（已按帧切分） */
  onEventData(cb: (data: ArrayBuffer) => void): void;

  /** 注册连接断开回调 */
  onClosed(cb: () => void): void;

  /** 断开全部连接 */
  disconnect(): Promise<void>;

  /** 事件通道是否已打开 */
  isEventOpen(): boolean;
}
