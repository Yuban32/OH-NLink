import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { CameraTarget } from '../../model/CameraTypes';
import { PacketCodec } from '../ptp/PacketCodec';
import { Logger } from '../util/Logger';
import { ICameraTransport, TransportKind } from './ICameraTransport';

const TAG: string = 'WifiTransport';
const MAX_FRAME_BYTES: number = 64 * 1024 * 1024;
const CONNECT_TIMEOUT_MS: number = 6000;

/**
 * Wi-Fi 传输层实现（docs/02 第 3 节）：基于 socket.TCPSocket 的双连接（命令 + 事件）。
 * TCP 粘包按 u32 帧长前缀切分（feed），非法帧头直接丢弃缓冲区。
 */
export class WifiTransport implements ICameraTransport {
  readonly kind: TransportKind = TransportKind.WIFI;
  private host: string = '';
  private port: number = 0;
  private cmdSock: socket.TCPSocket | undefined = undefined;
  private evtSock: socket.TCPSocket | undefined = undefined;
  private cmdBuf: Uint8Array = new Uint8Array(0);
  private evtBuf: Uint8Array = new Uint8Array(0);
  private dataCb: ((data: ArrayBuffer) => void) | undefined = undefined;
  private evtDataCb: ((data: ArrayBuffer) => void) | undefined = undefined;
  private closedCb: (() => void) | undefined = undefined;
  private eventOpen: boolean = false;
  private closing: boolean = false;
  private closed: boolean = false;

  async connect(target: CameraTarget): Promise<void> {
    this.host = target.host;
    this.port = target.port;
    this.closing = false;
    this.closed = false;
    this.cmdBuf = new Uint8Array(0);
    const s: socket.TCPSocket = socket.constructTCPSocketInstance();
    await s.bind({ address: '0.0.0.0', port: 0, family: 1 });
    try {
      await s.connect({
        address: { address: target.host, port: target.port, family: 1 },
        timeout: CONNECT_TIMEOUT_MS
      });
    } catch (e) {
      try {
        await s.close();
      } catch (closeErr) {
        Logger.debug(TAG, '命令通道连接失败后关闭 socket 忽略');
      }
      throw new Error('命令通道 ' + target.host + ':' + target.port + ' 连接失败: ' + Logger.errText(e));
    }
    this.cmdSock = s;
    await this.applyNoDelay(s, '命令通道');
    // 连接成功后再注册事件，避免 connect 失败路径误触发 onClosed
    s.on('message', (info: socket.SocketMessageInfo) => {
      this.cmdBuf = this.feed(this.cmdBuf, new Uint8Array(info.message), (frame: Uint8Array): void => {
        this.dispatchFrame(frame, this.dataCb);
      });
    });
    s.on('close', (): void => {
      this.notifyClosed('命令通道关闭');
    });
    s.on('error', (err: BusinessError): void => {
      this.notifyClosed('命令通道错误: ' + err.message);
    });
  }

  async openEventChannel(): Promise<void> {
    if (this.cmdSock === undefined) {
      throw new Error('命令通道未连接');
    }
    this.evtBuf = new Uint8Array(0);
    const s: socket.TCPSocket = socket.constructTCPSocketInstance();
    await s.bind({ address: '0.0.0.0', port: 0, family: 1 });
    try {
      await s.connect({
        address: { address: this.host, port: this.port, family: 1 },
        timeout: CONNECT_TIMEOUT_MS
      });
    } catch (e) {
      try {
        await s.close();
      } catch (closeErr) {
        Logger.debug(TAG, '事件通道连接失败后关闭 socket 忽略');
      }
      throw new Error('事件通道 ' + this.host + ':' + this.port + ' 连接失败: ' + Logger.errText(e));
    }
    this.evtSock = s;
    this.eventOpen = true;
    await this.applyNoDelay(s, '事件通道');
    s.on('message', (info: socket.SocketMessageInfo) => {
      this.evtBuf = this.feed(this.evtBuf, new Uint8Array(info.message), (frame: Uint8Array): void => {
        this.dispatchFrame(frame, this.evtDataCb);
      });
    });
    s.on('close', (): void => {
      this.eventOpen = false;
      this.notifyClosed('事件通道关闭');
    });
    s.on('error', (err: BusinessError): void => {
      this.eventOpen = false;
      this.notifyClosed('事件通道错误: ' + err.message);
    });
  }

  async send(data: ArrayBuffer): Promise<void> {
    const s: socket.TCPSocket | undefined = this.cmdSock;
    if (s === undefined) {
      throw new Error('命令通道未连接');
    }
    await s.send({ data: data });
  }

  /**
   * 关闭 Nagle（docs/03 记录 #8）：PTP 轮询式请求-响应协议对 Nagle+延迟 ACK
   * 交互引入的 40-200ms 尖刺极其敏感，是取景延迟/卡顿的最大单点来源。
   * 设置失败仅降级（不阻断连接），功能不受影响。
   */
  private async applyNoDelay(s: socket.TCPSocket, channel: string): Promise<void> {
    try {
      await s.setExtraOptions({ TCPNoDelay: true });
      Logger.debug(TAG, channel + ' TCPNoDelay 已启用');
    } catch (e) {
      Logger.warn(TAG, channel + ' TCPNoDelay 设置失败（延迟优化降级）: ' + Logger.errText(e));
    }
  }

  async sendEvent(data: ArrayBuffer): Promise<void> {
    const s: socket.TCPSocket | undefined = this.evtSock;
    if (s === undefined) {
      throw new Error('事件通道未连接');
    }
    await s.send({ data: data });
  }

  onData(cb: (data: ArrayBuffer) => void): void {
    this.dataCb = cb;
  }

  onEventData(cb: (data: ArrayBuffer) => void): void {
    this.evtDataCb = cb;
  }

  onClosed(cb: () => void): void {
    this.closedCb = cb;
  }

  isEventOpen(): boolean {
    return this.eventOpen;
  }

  async disconnect(): Promise<void> {
    this.closing = true;
    this.closed = true;
    this.eventOpen = false;
    const cmd: socket.TCPSocket | undefined = this.cmdSock;
    const evt: socket.TCPSocket | undefined = this.evtSock;
    this.cmdSock = undefined;
    this.evtSock = undefined;
    this.cmdBuf = new Uint8Array(0);
    this.evtBuf = new Uint8Array(0);
    if (cmd !== undefined) {
      cmd.off('message');
      cmd.off('close');
      cmd.off('error');
      try {
        await cmd.close();
      } catch (e) {
        Logger.debug(TAG, '命令通道关闭忽略');
      }
    }
    if (evt !== undefined) {
      evt.off('message');
      evt.off('close');
      evt.off('error');
      try {
        await evt.close();
      } catch (e) {
        Logger.debug(TAG, '事件通道关闭忽略');
      }
    }
  }

  /** TCP 粘包切分：按 u32 帧长前缀提取完整帧，返回剩余缓冲 */
  private feed(buf: Uint8Array, chunk: Uint8Array, onFrame: (frame: Uint8Array) => void): Uint8Array {
    let acc: Uint8Array = WifiTransport.concat(buf, chunk);
    while (true) {
      if (acc.length < 4) {
        break;
      }
      const total = PacketCodec.peekFrameLength(acc);
      // 最小合法帧为 8 字节（Probe：u32 length + u32 type）
      if (total < 8 || total > MAX_FRAME_BYTES) {
        Logger.warn(TAG, '帧头非法 length=' + total + '，丢弃缓冲区');
        return new Uint8Array(0);
      }
      if (acc.length < total) {
        break;
      }
      const frame = acc.slice(0, total);
      acc = acc.slice(total);
      onFrame(frame);
    }
    return acc;
  }

  private dispatchFrame(frame: Uint8Array, cb: ((data: ArrayBuffer) => void) | undefined): void {
    if (cb === undefined) {
      return;
    }
    cb(PacketCodec.uint8ToBuffer(frame));
  }

  private notifyClosed(reason: string): void {
    if (this.closing || this.closed) {
      return;
    }
    this.closed = true;
    this.eventOpen = false;
    Logger.warn(TAG, '连接断开: ' + reason);
    const cb = this.closedCb;
    if (cb !== undefined) {
      cb();
    }
  }

  private static concat(a: Uint8Array, b: Uint8Array): Uint8Array {
    const out = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }
}
