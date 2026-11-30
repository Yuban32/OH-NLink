import { util } from '@kit.ArkTS';

/**
 * 二进制写入器（可扩容）。PTP/IP 帧头与 PTP 数据集均为小端序
 * （Z50II 实测，docs/03 §7）。
 */
export class ByteWriter {
  private buf: ArrayBuffer;
  private view: DataView;
  private len: number = 0;

  constructor(capacity: number = 64) {
    const cap = capacity < 16 ? 16 : capacity;
    this.buf = new ArrayBuffer(cap);
    this.view = new DataView(this.buf);
  }

  private ensure(extra: number): void {
    const need = this.len + extra;
    if (need <= this.buf.byteLength) {
      return;
    }
    let next = this.buf.byteLength * 2;
    while (next < need) {
      next = next * 2;
    }
    const bigger = new ArrayBuffer(next);
    new Uint8Array(bigger).set(new Uint8Array(this.buf, 0, this.len));
    this.buf = bigger;
    this.view = new DataView(this.buf);
  }

  length(): number {
    return this.len;
  }

  toBuffer(): ArrayBuffer {
    const out = new ArrayBuffer(this.len);
    new Uint8Array(out).set(new Uint8Array(this.buf, 0, this.len));
    return out;
  }

  writeU8(v: number): void {
    this.ensure(1);
    this.view.setUint8(this.len, v);
    this.len += 1;
  }

  writeU16LE(v: number): void {
    this.ensure(2);
    this.view.setUint16(this.len, v, true);
    this.len += 2;
  }

  writeU16BE(v: number): void {
    this.ensure(2);
    this.view.setUint16(this.len, v, false);
    this.len += 2;
  }

  writeU32LE(v: number): void {
    this.ensure(4);
    this.view.setUint32(this.len, v, true);
    this.len += 4;
  }

  writeU32BE(v: number): void {
    this.ensure(4);
    this.view.setUint32(this.len, v, false);
    this.len += 4;
  }

  writeU64LE(v: number): void {
    const lo = v % 4294967296;
    const hi = Math.floor(v / 4294967296);
    this.writeU32LE(lo >>> 0);
    this.writeU32LE(hi >>> 0);
  }

  writeU64BE(v: number): void {
    const hi = Math.floor(v / 4294967296);
    const lo = v % 4294967296;
    this.writeU32BE(hi >>> 0);
    this.writeU32BE(lo >>> 0);
  }

  writeBytes(u8: Uint8Array): void {
    this.ensure(u8.length);
    for (let i = 0; i < u8.length; i++) {
      this.view.setUint8(this.len + i, u8[i]);
    }
    this.len += u8.length;
  }

  /** PTP String：u8 字符数（含结尾 null）+ UTF-8 内容 + 0x00 */
  writePtpString(s: string): void {
    const encoder = new util.TextEncoder();
    const body = encoder.encodeInto(s);
    const count = body.length + 1;
    this.writeU8(count > 255 ? 255 : count);
    this.writeBytes(body);
    this.writeU8(0);
  }
}
