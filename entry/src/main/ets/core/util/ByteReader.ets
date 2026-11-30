/**
 * 二进制读取器。PTP/IP 帧头与 PTP 数据集均为小端序
 * （Z50II USB 实测确认，见 docs/03-ptp-protocol-notes.md §2、§7）。
 */
export class ByteReader {
  private readonly view: DataView;
  private readonly total: number;
  private pos: number = 0;

  constructor(buf: ArrayBuffer) {
    this.view = new DataView(buf, 0, buf.byteLength);
    this.total = buf.byteLength;
  }

  static fromUint8(u8: Uint8Array): ByteReader {
    return new ByteReader(Uint8CopyUtil.copyToArrayBuffer(u8));
  }

  totalLength(): number {
    return this.total;
  }

  position(): number {
    return this.pos;
  }

  remaining(): number {
    return this.total - this.pos;
  }

  skip(n: number): void {
    this.pos += n;
    if (this.pos > this.total) {
      this.pos = this.total;
    }
  }

  readU8(): number {
    const v = this.view.getUint8(this.pos);
    this.pos += 1;
    return v;
  }

  readU16LE(): number {
    const v = this.view.getUint16(this.pos, true);
    this.pos += 2;
    return v;
  }

  readU16BE(): number {
    const v = this.view.getUint16(this.pos, false);
    this.pos += 2;
    return v;
  }

  readU32LE(): number {
    const v = this.view.getUint32(this.pos, true);
    this.pos += 4;
    return v;
  }

  readU32BE(): number {
    const v = this.view.getUint32(this.pos, false);
    this.pos += 4;
    return v;
  }

  /** uint64 小端，按 lo + hi * 2^32 组合（容量值远小于 2^53，安全） */
  readU64LE(): number {
    const lo = this.view.getUint32(this.pos, true);
    const hi = this.view.getUint32(this.pos + 4, true);
    this.pos += 8;
    return lo + hi * 4294967296;
  }

  /** uint64 大端，按 hi * 2^32 + lo 组合 */
  readU64BE(): number {
    const hi = this.view.getUint32(this.pos, false);
    const lo = this.view.getUint32(this.pos + 4, false);
    this.pos += 8;
    return hi * 4294967296 + lo;
  }

  readBytes(n: number): Uint8Array {
    if (n <= 0) {
      return new Uint8Array(0);
    }
    const take = Math.min(n, this.remaining());
    const out = new Uint8Array(take);
    for (let i = 0; i < take; i++) {
      out[i] = this.view.getUint8(this.pos + i);
    }
    this.pos += take;
    return out;
  }

  /**
   * PTP String：u8 字符数（含结尾 null）+ N × UTF-16LE 码元。
   * Z50II 实测："DSC_0005.JPG" → 0x0D + 12 字符 + null，共 13 码元 26 字节。
   */
  readPtpString(): string {
    const count = this.readU8();
    if (count <= 0) {
      return '';
    }
    let out = '';
    for (let i = 0; i < count; i++) {
      if (this.remaining() < 2) {
        break;
      }
      const code = this.view.getUint16(this.pos, true);
      this.pos += 2;
      if (code !== 0) {
        out += String.fromCharCode(code);
      }
    }
    return out;
  }

  /** 读取剩余全部字节（Data 包数据） */
  readRest(): Uint8Array {
    return this.readBytes(this.remaining());
  }
}

/** 仅用于 ByteReader.fromUint8 的辅助（避免循环依赖写在 ByteReader 内） */
class Uint8CopyUtil {
  static copyToArrayBuffer(u8: Uint8Array): ArrayBuffer {
    const ab = new ArrayBuffer(u8.length);
    new Uint8Array(ab).set(u8);
    return ab;
  }
}
