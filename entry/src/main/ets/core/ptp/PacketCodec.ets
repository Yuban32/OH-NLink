import { ByteReader } from '../util/ByteReader';
import { ByteWriter } from '../util/ByteWriter';
import { PtpPacketType } from './PtpConstants';

/** InitCommandAck 有效负载 */
export class InitCommandAckData {
  connectionNumber: number = 0;
  deviceName: string = '';
  protocolVersion: number = 0;
}

/** 数据包解码结果（帧级，不含数据集语义） */
export class DecodedPacket {
  type: number = 0;
  transactionId: number = 0;
  /** OperationRequest / Event / Response 的 opcode 或 eventCode */
  code: number = 0;
  /** 通用参数（小端帧头字段） */
  params: Array<number> = [];
  /** Data / DataEnd 携带的字节 */
  payload: ArrayBuffer | undefined = undefined;
  /** DataStart 声明的总长度 */
  totalLength: number = 0;
  /** InitCommandAck 专用 */
  initAck: InitCommandAckData | undefined = undefined;
}

/**
 * PTP/IP 包编解码器。
 * 帧结构：uint32 length（含自身）+ uint32 packetType + payload，全部小端序
 * （ISO 15740 / libgphoto2 ptpip.c；类型字段为 u32，docs/03 §7 记录 #3）。
 * 纯逻辑、无 SDK 依赖，配单测（entry/src/test/PtpCodec.test.ets）。
 */
export class PacketCodec {
  /** InitCommandRequest：GUID(16) + 设备名(UTF-16LE, \0 结尾) + 协议版本(0x00010000) */
  static encodeInitCommandRequest(guid: Uint8Array, friendlyName: string): ArrayBuffer {
    const w = new ByteWriter(128);
    const nameParts: Array<number> = [];
    for (let i = 0; i < friendlyName.length; i++) {
      const c = friendlyName.charCodeAt(i);
      nameParts.push(c & 0xFF);
      nameParts.push((c >> 8) & 0xFF);
    }
    nameParts.push(0);
    nameParts.push(0);
    // 帧头：u32 总长（含自身）+ u32 包类型（docs/03 §2）
    const total = 4 + 4 + 16 + nameParts.length + 4;
    w.writeU32LE(total);
    w.writeU32LE(PtpPacketType.INIT_CMD_REQUEST);
    w.writeBytes(guid.length === 16 ? guid : PacketCodec.zeroGuid());
    for (const b of nameParts) {
      w.writeU8(b);
    }
    w.writeU32LE(0x00010000);
    return w.toBuffer();
  }

  static encodeInitEventRequest(connectionNumber: number): ArrayBuffer {
    const w = new ByteWriter(16);
    w.writeU32LE(4 + 4 + 4);
    w.writeU32LE(PtpPacketType.INIT_EVT_REQUEST);
    w.writeU32LE(connectionNumber >>> 0);
    return w.toBuffer();
  }

  static encodeProbeRequest(): ArrayBuffer {
    const w = new ByteWriter(8);
    w.writeU32LE(8);
    w.writeU32LE(PtpPacketType.PROBE_REQUEST);
    return w.toBuffer();
  }

  static encodeProbeResponse(): ArrayBuffer {
    const w = new ByteWriter(8);
    w.writeU32LE(8);
    w.writeU32LE(PtpPacketType.PROBE_RESPONSE);
    return w.toBuffer();
  }

  /**
   * OperationRequest：dataPhaseInfo(u32) + opCode(u16) + transactionId(u32) + 最多 5 个 u32 参数。
   * dataPhaseInfo：1 = 无数据相位/数据在相机侧（data-in），2 = 主机 data-out 相位
   * （竞品互证：尼康官方 App 逆向 + libgphoto2；恒写 1 会让 data-out 命令失效，
   * 当前所有操作均为 data-in/无数据，固定 1）
   */
  static encodeOperationRequest(opcode: number, transactionId: number, params: Array<number>): ArrayBuffer {
    const count = params.length > 5 ? 5 : params.length;
    const w = new ByteWriter(32 + count * 4);
    w.writeU32LE(4 + 4 + 4 + 2 + 4 + count * 4);
    w.writeU32LE(PtpPacketType.OP_REQUEST);
    w.writeU32LE(1);
    w.writeU16LE(opcode);
    w.writeU32LE(transactionId >>> 0);
    for (let i = 0; i < count; i++) {
      w.writeU32LE(params[i] >>> 0);
    }
    return w.toBuffer();
  }

  /** Cancel：transactionId(u32)，总长 12B（竞品基准实现互证：载荷仅事务号） */
  static encodeCancel(transactionId: number): ArrayBuffer {
    const w = new ByteWriter(12);
    w.writeU32LE(12);
    w.writeU32LE(PtpPacketType.CANCEL);
    w.writeU32LE(transactionId >>> 0);
    return w.toBuffer();
  }

  /** 从字节流头部解析帧头（不消费，供粘包切分判断长度） */
  static peekFrameLength(u8: Uint8Array): number {
    if (u8.length < 4) {
      return 0;
    }
    const view = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
    return view.getUint32(0, true);
  }

  /** 解析一个完整帧（调用方保证 u8 是单个完整包） */
  static decodeFrame(u8: Uint8Array): DecodedPacket {
    const out = new DecodedPacket();
    const r = ByteReader.fromUint8(u8);
    const totalLen = r.readU32LE();
    const type = r.readU32LE();
    out.type = type;
    const bodyLen = totalLen - 8;
    switch (type) {
      case PtpPacketType.INIT_CMD_ACK: {
        const ack = new InitCommandAckData();
        ack.connectionNumber = r.readU32LE();
        // 相机 GUID 16B（竞品/libgphoto2 互证：connId u32@0 + 相机 GUID 16B@4 + UTF-16LE 相机名@20）
        r.skip(16);
        // 相机名：UTF-16LE null 结尾，末尾 4 字节为协议版本（docs/03 §2）
        let name = '';
        while (r.remaining() > 4) {
          const code = r.readU16LE();
          if (code === 0) {
            break;
          }
          name += String.fromCharCode(code);
        }
        if (r.remaining() > 4) {
          r.skip(r.remaining() - 4);
        }
        ack.deviceName = name;
        if (r.remaining() >= 4) {
          ack.protocolVersion = r.readU32LE();
        }
        out.initAck = ack;
        break;
      }
      case PtpPacketType.INIT_CMD_FAIL: {
        // 相机拒绝握手/事件通道：u32 错误码（借用 code 字段带回，docs/03 §2）
        if (r.remaining() >= 4) {
          out.code = r.readU32LE();
        }
        break;
      }
      case PtpPacketType.INIT_EVT_REQUEST:
      case PtpPacketType.INIT_EVT_ACK:
        out.transactionId = 0;
        break;
      case PtpPacketType.OP_REQUEST: {
        out.code = r.readU16LE();
        out.transactionId = r.readU32LE();
        while (r.remaining() >= 4) {
          out.params.push(r.readU32LE());
        }
        break;
      }
      case PtpPacketType.OP_RESPONSE: {
        out.code = r.readU16LE();
        out.transactionId = r.readU32LE();
        while (r.remaining() >= 4) {
          out.params.push(r.readU32LE());
        }
        break;
      }
      case PtpPacketType.EVENT: {
        // 尼康真机实证：EVENT 载荷 = code u16 + params，无事务号
        // （竞品基准实现 parseEvent 同构，真机全天日志互证，docs/03 §7 记录 #5；
        //  规范布局的 txid u32 会使 params 整体错位 4 字节）
        out.code = r.readU16LE();
        while (r.remaining() >= 4) {
          out.params.push(r.readU32LE());
        }
        break;
      }
      case PtpPacketType.DATA_START: {
        out.transactionId = r.readU32LE();
        out.totalLength = r.readU64LE();
        break;
      }
      case PtpPacketType.DATA: {
        out.transactionId = r.readU32LE();
        const restData = r.readRest();
        out.payload = PacketCodec.uint8ToBuffer(restData);
        break;
      }
      case PtpPacketType.DATA_END: {
        // DataEnd：txid + 尾部数据（无 u64 长度字段，docs/03 §7 记录 #3）
        out.transactionId = r.readU32LE();
        const rest = r.readRest();
        if (rest.length > 0) {
          out.payload = PacketCodec.uint8ToBuffer(rest);
        }
        break;
      }
      case PtpPacketType.CANCEL: {
        out.transactionId = r.readU32LE();
        break;
      }
      case PtpPacketType.PROBE_REQUEST:
      case PtpPacketType.PROBE_RESPONSE:
      default:
        break;
    }
    if (bodyLen < 0) {
      out.type = 0;
    }
    return out;
  }

  /** 字节转十六进制串（诊断日志用） */
  static toHexString(u8: Uint8Array): string {
    let out = '';
    for (let i = 0; i < u8.length; i++) {
      const h = u8[i].toString(16);
      out += h.length === 1 ? '0' + h : h;
    }
    return out;
  }

  static uint8ToBuffer(u8: Uint8Array): ArrayBuffer {
    const ab = new ArrayBuffer(u8.length);
    new Uint8Array(ab).set(u8);
    return ab;
  }

  private static zeroGuid(): Uint8Array {
    return new Uint8Array(16);
  }
}
