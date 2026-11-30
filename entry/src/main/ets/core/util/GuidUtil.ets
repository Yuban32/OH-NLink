import { cryptoFramework } from '@kit.CryptoArchitectureKit';

/** GUID 生成工具：随机 16 字节，首次生成后持久化到 Preferences */
export class GuidUtil {
  static async randomGuid(): Promise<Uint8Array> {
    const random = cryptoFramework.createRandom();
    const blob = await random.generateRandom(16);
    return blob.data;
  }

  static copyToArrayBuffer(u8: Uint8Array): ArrayBuffer {
    const ab = new ArrayBuffer(u8.length);
    new Uint8Array(ab).set(u8);
    return ab;
  }

  static toHexString(u8: Uint8Array): string {
    let s = '';
    for (let i = 0; i < u8.length; i++) {
      const hi = (u8[i] >> 4) & 0x0F;
      const lo = u8[i] & 0x0F;
      s += hi.toString(16) + lo.toString(16);
    }
    return s;
  }

  static fromHexString(hex: string): Uint8Array {
    const clean = hex.trim().toLowerCase();
    const out = new Uint8Array(16);
    for (let i = 0; i < 16; i++) {
      const start = i * 2;
      if (start + 1 >= clean.length) {
        out[i] = 0;
        continue;
      }
      out[i] = parseInt(clean.substring(start, start + 2), 16);
    }
    return out;
  }
}
