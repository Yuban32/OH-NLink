import { ICameraTransport } from '../transport/ICameraTransport';
import { DecodedPacket, InitCommandAckData, PacketCodec } from './PacketCodec';
import { PtpPacketType } from './PtpConstants';
import { Logger } from '../util/Logger';

const TAG: string = 'PtpSession';

/** 一次 PTP 事务的执行结果 */
export class PtpResult {
  responseCode: number = 0;
  params: Array<number> = [];
  data: ArrayBuffer | undefined = undefined;
}

/** 事件通道上报的 PTP 事件 */
export class PtpEvent {
  eventCode: number = 0;
  transactionId: number = 0;
  params: Array<number> = [];
}

/** 排队/进行中的事务 */
class PendingOp {
  opcode: number = 0;
  transactionId: number = 0;
  params: Array<number> = [];
  expectData: boolean = false;
  dataChunks: Array<ArrayBuffer> = [];
  resolve: (r: PtpResult) => void = (r: PtpResult): void => {};
  reject: (e: Error) => void = (e: Error): void => {};
}

/**
 * PTP/IP 会话层（docs/02 第 2 节）：
 * - 事务 id 分配（标准 PTP：OpenSession 的 TransactionID 为 0，CameraClient 在
 *   OpenSession 前调用 resetTransactionId；会话内后续操作从 1 递增）
 * - 命令串行队列：同一会话同时只允许一个未完成事务（尼康设备行为）
 * - 数据段组装：DataStart/Data/DataEnd 合并后随 OpResponse 一并返回
 * - 握手（InitCommandRequest/Ack）与事件通道初始化（InitEventRequest/Ack）
 * - 事件分发、Probe 保活应答
 */
export class PtpSession {
  private transport: ICameraTransport;
  private txCounter: number = 0;
  private queue: Array<PendingOp> = [];
  private current: PendingOp | undefined = undefined;
  private handshakeResolve: ((ack: InitCommandAckData) => void) | undefined = undefined;
  private handshakeReject: ((e: Error) => void) | undefined = undefined;
  private evtAckResolve: (() => void) | undefined = undefined;
  private evtAckReject: ((e: Error) => void) | undefined = undefined;
  private eventListeners: Array<(ev: PtpEvent) => void> = [];
  private closedListeners: Array<() => void> = [];
  private closed: boolean = false;

  constructor(transport: ICameraTransport) {
    this.transport = transport;
    transport.onData((data: ArrayBuffer): void => {
      this.handleCommandFrame(data);
    });
    transport.onEventData((data: ArrayBuffer): void => {
      this.handleEventFrame(data);
    });
    transport.onClosed((): void => {
      this.failAll('连接已断开');
    });
  }

  /** 重置事务计数（OpenSession 前 CameraClient 调用，使其 txid=0） */
  resetTransactionId(): void {
    this.txCounter = 0;
  }

  /** PTP/IP 握手：发送 InitCommandRequest，等待 InitCommandAck */
  handshake(guid: Uint8Array, friendlyName: string): Promise<InitCommandAckData> {
    return new Promise<InitCommandAckData>((resolve: (ack: InitCommandAckData) => void, reject: (e: Error) => void) => {
      if (this.closed) {
        reject(new Error('连接已断开'));
        return;
      }
      this.handshakeResolve = resolve;
      this.handshakeReject = reject;
      const req = PacketCodec.encodeInitCommandRequest(guid, friendlyName);
      Logger.info(TAG, 'InitCommandRequest(' + req.byteLength + 'B): ' + PacketCodec.toHexString(new Uint8Array(req)));
      this.transport.send(req).catch((e: Error): void => {
        this.failHandshake(e);
      });
    });
  }

  /** 初始化事件通道：先建立第二条 TCP 连接，再发 InitEventRequest(connectionNumber) 等 InitEventAck */
  initEventChannel(connectionNumber: number): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      if (this.closed) {
        reject(new Error('连接已断开'));
        return;
      }
      this.evtAckResolve = resolve;
      this.evtAckReject = reject;
      this.transport.openEventChannel().then((): Promise<void> => {
        return this.transport.sendEvent(PacketCodec.encodeInitEventRequest(connectionNumber));
      }).catch((e: Error): void => {
        this.failEvtAck(e);
      });
    });
  }

  /** 事件通道保活 PING（竞品真机实证：InitEventAck 后立即发送；缺少时相机 ~4s 后断开并严拒后续连接） */
  sendEventKeepalive(): Promise<void> {
    if (this.closed) {
      return Promise.reject(new Error('连接已断开'));
    }
    return this.transport.sendEvent(PacketCodec.encodeProbeRequest());
  }

  /** 命令通道空闲保活 PING（事务进行中跳过；PONG 由帧分发静默处理） */
  sendKeepalive(): Promise<void> {
    if (this.closed || this.current !== undefined) {
      return Promise.resolve();
    }
    return this.transport.send(PacketCodec.encodeProbeRequest());
  }

  /** 执行一次 PTP 事务（串行排队执行） */
  execute(opcode: number, params: Array<number>, expectData: boolean): Promise<PtpResult> {
    return new Promise<PtpResult>((resolve: (r: PtpResult) => void, reject: (e: Error) => void) => {
      if (this.closed) {
        reject(new Error('连接已断开'));
        return;
      }
      const op = new PendingOp();
      op.opcode = opcode;
      op.params = params;
      op.expectData = expectData;
      op.resolve = resolve;
      op.reject = reject;
      this.queue.push(op);
      this.pump();
    });
  }

  registerEventListener(listener: (ev: PtpEvent) => void): void {
    this.eventListeners.push(listener);
  }

  unregisterEventListener(listener: (ev: PtpEvent) => void): void {
    for (let i = this.eventListeners.length - 1; i >= 0; i--) {
      if (this.eventListeners[i] === listener) {
        this.eventListeners.splice(i, 1);
      }
    }
  }

  /** 注册连接断开回调（failAll 时触发一次，供连接层触发重连） */
  registerClosedListener(listener: () => void): void {
    this.closedListeners.push(listener);
  }

  unregisterClosedListener(listener: () => void): void {
    for (let i = this.closedListeners.length - 1; i >= 0; i--) {
      if (this.closedListeners[i] === listener) {
        this.closedListeners.splice(i, 1);
      }
    }
  }

  isClosed(): boolean {
    return this.closed;
  }

  private pump(): void {
    if (this.current !== undefined || this.closed) {
      return;
    }
    const next = this.queue.shift();
    if (next === undefined) {
      return;
    }
    this.current = next;
    next.transactionId = this.txCounter;
    this.txCounter += 1;
    Logger.debug(TAG, 'OP 0x' + next.opcode.toString(16) + ' txid=' + next.transactionId);
    this.transport.send(PacketCodec.encodeOperationRequest(next.opcode, next.transactionId, next.params)).catch((e: Error): void => {
      this.failCurrent(e);
    });
  }

  private handleCommandFrame(data: ArrayBuffer): void {
    const p = PacketCodec.decodeFrame(new Uint8Array(data));
    switch (p.type) {
      case PtpPacketType.INIT_CMD_ACK: {
        if (p.initAck === undefined) {
          break;
        }
        const resolve = this.handshakeResolve;
        if (resolve !== undefined) {
          this.handshakeResolve = undefined;
          this.handshakeReject = undefined;
          resolve(p.initAck);
        }
        break;
      }
      case PtpPacketType.INIT_CMD_FAIL: {
        // 相机拒绝握手/事件通道：u32 错误码（docs/03 §2）
        const reason: string = '相机拒绝连接（InitFail 0x' + p.code.toString(16) + '）';
        Logger.warn(TAG, reason);
        const err = new Error(reason);
        this.failHandshake(err);
        this.failEvtAck(err);
        break;
      }
      case PtpPacketType.INIT_EVT_ACK: {
        this.resolveEvtAck();
        break;
      }
      case PtpPacketType.PROBE_REQUEST: {
        // 相机保活探测，必须应答（与进行中的事务互不影响）
        this.transport.send(PacketCodec.encodeProbeResponse()).catch((e: Error): void => {
          Logger.warn(TAG, 'Probe 应答失败: ' + e.message);
        });
        break;
      }
      case PtpPacketType.DATA_START: {
        const op = this.current;
        if (op !== undefined) {
          op.dataChunks = [];
        }
        break;
      }
      case PtpPacketType.DATA:
      case PtpPacketType.DATA_END: {
        const op = this.current;
        if (op !== undefined && p.payload !== undefined) {
          op.dataChunks.push(p.payload);
        }
        break;
      }
      case PtpPacketType.OP_RESPONSE: {
        this.onOpResponse(p);
        break;
      }
      case PtpPacketType.EVENT: {
        // 容错：个别固件会把事件发到命令通道（保留原始字节用于核验载荷布局）
        Logger.debug(TAG, 'EVENT 帧（命令通道）: ' + PacketCodec.toHexString(new Uint8Array(data)));
        this.emitEvent(p);
        break;
      }
      case PtpPacketType.PROBE_RESPONSE: {
        Logger.debug(TAG, '命令通道 PONG（保活应答）');
        break;
      }
      default:
        Logger.warn(TAG, '命令通道未知包类型 0x' + p.type.toString(16));
        break;
    }
  }

  private handleEventFrame(data: ArrayBuffer): void {
    const p = PacketCodec.decodeFrame(new Uint8Array(data));
    switch (p.type) {
      case PtpPacketType.INIT_EVT_ACK: {
        this.resolveEvtAck();
        break;
      }
      case PtpPacketType.PROBE_REQUEST: {
        this.transport.sendEvent(PacketCodec.encodeProbeResponse()).catch((e: Error): void => {
          Logger.warn(TAG, '事件通道 Probe 应答失败: ' + e.message);
        });
        break;
      }
      case PtpPacketType.EVENT: {
        Logger.debug(TAG, 'EVENT 帧: ' + PacketCodec.toHexString(new Uint8Array(data)));
        this.emitEvent(p);
        break;
      }
      case PtpPacketType.PROBE_RESPONSE: {
        Logger.debug(TAG, '事件通道 PONG（保活应答）');
        break;
      }
      default:
        Logger.warn(TAG, '事件通道未知包类型 0x' + p.type.toString(16));
        break;
    }
  }

  private onOpResponse(p: DecodedPacket): void {
    const op = this.current;
    if (op === undefined) {
      Logger.warn(TAG, '收到无对应事务的响应 code=0x' + p.code.toString(16));
      return;
    }
    if (p.transactionId !== op.transactionId) {
      Logger.warn(TAG, '事务 id 不匹配: ' + p.transactionId + ' != ' + op.transactionId);
    }
    this.current = undefined;
    const result = new PtpResult();
    result.responseCode = p.code;
    result.params = p.params;
    result.data = this.mergeChunks(op);
    if (p.code !== 0x2001) {
      // 非 OK 响应单列日志（OK 高频不刷屏）：定位厂商操作被拒/忙的关键依据
      Logger.warn(TAG, 'OP 0x' + op.opcode.toString(16) + ' 响应 0x' + p.code.toString(16) +
        '（txid=' + op.transactionId + '）');
    }
    op.resolve(result);
    this.pump();
  }

  private resolveEvtAck(): void {
    const resolve = this.evtAckResolve;
    if (resolve !== undefined) {
      this.evtAckResolve = undefined;
      this.evtAckReject = undefined;
      resolve();
    }
  }

  private failHandshake(err: Error): void {
    const reject = this.handshakeReject;
    if (reject !== undefined) {
      this.handshakeResolve = undefined;
      this.handshakeReject = undefined;
      reject(err);
    }
  }

  private failEvtAck(err: Error): void {
    const reject = this.evtAckReject;
    if (reject !== undefined) {
      this.evtAckResolve = undefined;
      this.evtAckReject = undefined;
      reject(err);
    }
  }

  private emitEvent(p: DecodedPacket): void {
    const ev = new PtpEvent();
    ev.eventCode = p.code;
    ev.transactionId = p.transactionId;
    ev.params = p.params;
    let paramText = '';
    for (const param of ev.params) {
      paramText += (paramText === '' ? '' : ',') + '0x' + (param >>> 0).toString(16);
    }
    Logger.debug(TAG, '事件 0x' + ev.eventCode.toString(16) + '（' + ev.params.length + ' 参数: ' +
      (paramText === '' ? '无' : paramText) + '）');
    for (const listener of this.eventListeners) {
      try {
        listener(ev);
      } catch (e) {
        Logger.warn(TAG, '事件监听器异常');
      }
    }
  }

  private mergeChunks(op: PendingOp): ArrayBuffer | undefined {
    if (op.dataChunks.length === 0) {
      return undefined;
    }
    let total = 0;
    for (const chunk of op.dataChunks) {
      total += chunk.byteLength;
    }
    const out = new ArrayBuffer(total);
    const view = new Uint8Array(out);
    let offset = 0;
    for (const chunk of op.dataChunks) {
      view.set(new Uint8Array(chunk), offset);
      offset += chunk.byteLength;
    }
    return out;
  }

  private failCurrent(err: Error): void {
    const op = this.current;
    if (op === undefined) {
      return;
    }
    this.current = undefined;
    op.reject(err);
    this.pump();
  }

  private failAll(reason: string): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    const err = new Error(reason);
    this.failHandshake(err);
    this.failEvtAck(err);
    const op = this.current;
    if (op !== undefined) {
      this.current = undefined;
      op.reject(err);
    }
    while (this.queue.length > 0) {
      const next = this.queue.shift();
      if (next === undefined) {
        break;
      }
      next.reject(err);
    }
    for (const listener of this.closedListeners) {
      try {
        listener();
      } catch (e) {
        Logger.warn(TAG, '断开监听器异常');
      }
    }
  }
}
