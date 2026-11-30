import { ByteReader } from '../util/ByteReader';
import { PtpDataType } from './PtpConstants';

/**
 * GetDeviceInfo 数据集解析结果。
 * 数据集字节序：小端（Z50II V1.11 USB/MTP 实测，docs/03 §7 记录 #1）。
 */
export class DeviceInfoParsed {
  standardVersion: number = 0;
  vendorExtensionId: number = 0;
  vendorExtensionDesc: string = '';
  operationsSupported: Array<number> = [];
  eventsSupported: Array<number> = [];
  propsSupported: Array<number> = [];
  captureFormats: Array<number> = [];
  imageFormats: Array<number> = [];
  manufacturer: string = '';
  model: string = '';
  deviceVersion: string = '';
  serialNumber: string = '';
}

/** GetObjectInfo 数据集解析结果 */
export class ObjectInfoParsed {
  storageId: number = 0;
  objectFormat: number = 0;
  protectionStatus: number = 0;
  compressedSize: number = 0;
  imageWidth: number = 0;
  imageHeight: number = 0;
  parentObject: number = 0;
  sequenceNumber: number = 0;
  filename: string = '';
  captureDate: string = '';
  modificationDate: string = '';
}

/** GetStorageInfo 数据集解析结果 */
export class StorageInfoParsed {
  storageType: number = 0;
  filesystemType: number = 0;
  accessCapability: number = 0;
  maxCapacity: number = 0;
  freeSpaceInBytes: number = 0;
  freeSpaceInImages: number = 0;
  storageDescription: string = '';
  volumeLabel: string = '';
}

/** GetDevicePropDesc 数据集解析结果（数值型） */
export class PropDescParsed {
  propCode: number = 0;
  dataType: number = 0;
  getSet: number = 0;
  defaultValue: number = 0;
  currentValue: number = 0;
  currentString: string = '';
  isString: boolean = false;
  formFlag: number = 0;
  enumValues: Array<number> = [];
}

/**
 * PTP 数据集解析器。全部多字节字段小端序（ISO 15740 over 小端总线 +
 * Z50II USB 实测确认，docs/03 §7 记录 #1）。
 */
export class Datasets {
  static parseDeviceInfo(buf: ArrayBuffer): DeviceInfoParsed {
    const out = new DeviceInfoParsed();
    const r = ByteReader.fromUint8(Datasets.toUint8(buf));
    out.standardVersion = r.readU16LE();
    out.vendorExtensionId = r.readU32LE();
    r.readU16LE(); // VendorExtensionVersion
    out.vendorExtensionDesc = r.readPtpString();
    r.readU16LE(); // FunctionalMode
    out.operationsSupported = Datasets.readU16Array(r);
    out.eventsSupported = Datasets.readU16Array(r);
    out.propsSupported = Datasets.readU16Array(r);
    out.captureFormats = Datasets.readU16Array(r);
    out.imageFormats = Datasets.readU16Array(r);
    out.manufacturer = r.readPtpString();
    out.model = r.readPtpString();
    out.deviceVersion = r.readPtpString();
    out.serialNumber = r.readPtpString();
    return out;
  }

  /**
   * ObjectInfo 固定段 52 字节（Z50II 实测字节级确认，docs/03 §7）：
   * storageId(u32) objectFormat(u16) protection(u16) compressedSize(u32)
   * thumbFormat(u16) thumbSize(u32) thumbW(u32) thumbH(u32)
   * imageW(u32) imageH(u32) imageDepth(u32) parentObject(u32)
   * assocType(u16) assocDesc(u32) sequenceNumber(u32)
   * + filename/captureDate/modDate/keywords 四个 PTP-STR。
   */
  static parseObjectInfo(buf: ArrayBuffer): ObjectInfoParsed {
    const out = new ObjectInfoParsed();
    const r = ByteReader.fromUint8(Datasets.toUint8(buf));
    out.storageId = r.readU32LE();
    out.objectFormat = r.readU16LE();
    out.protectionStatus = r.readU16LE();
    out.compressedSize = r.readU32LE();
    r.readU16LE(); // ThumbFormat
    r.readU32LE(); // ThumbCompressedSize
    r.readU32LE(); // ThumbPixWidth
    r.readU32LE(); // ThumbPixHeight
    out.imageWidth = r.readU32LE();
    out.imageHeight = r.readU32LE();
    r.readU32LE(); // ImageBitDepth
    out.parentObject = r.readU32LE();
    r.readU16LE(); // AssociationType
    r.readU32LE(); // AssociationDesc
    out.sequenceNumber = r.readU32LE();
    out.filename = r.readPtpString();
    out.captureDate = r.readPtpString();
    out.modificationDate = r.readPtpString();
    r.readPtpString(); // Keywords
    return out;
  }

  static parseStorageInfo(buf: ArrayBuffer): StorageInfoParsed {
    const out = new StorageInfoParsed();
    const r = ByteReader.fromUint8(Datasets.toUint8(buf));
    out.storageType = r.readU16LE();
    out.filesystemType = r.readU16LE();
    out.accessCapability = r.readU16LE();
    out.maxCapacity = r.readU64LE();
    out.freeSpaceInBytes = r.readU64LE();
    out.freeSpaceInImages = r.readU32LE();
    out.storageDescription = r.readPtpString();
    out.volumeLabel = r.readPtpString();
    return out;
  }

  static parsePropDesc(buf: ArrayBuffer): PropDescParsed {
    const out = new PropDescParsed();
    const r = ByteReader.fromUint8(Datasets.toUint8(buf));
    out.propCode = r.readU16LE();
    out.dataType = r.readU16LE();
    out.getSet = r.readU8();
    if (out.dataType === PtpDataType.STR) {
      out.isString = true;
      out.currentString = r.readPtpString();
      out.formFlag = r.readU8();
      return out;
    }
    out.defaultValue = Datasets.readNumericByType(r, out.dataType);
    out.currentValue = Datasets.readNumericByType(r, out.dataType);
    out.formFlag = r.readU8();
    // FormFlag: 0x00 无, 0x01 Range(3 值), 0x02 枚举
    // Z50II 实测：数值型 PropDesc 含 两个值（default + current）；
    // 枚举 count 为 u16（FNumber=17、ExposureTime=52、EV=31，字节级吻合）
    if (out.formFlag === 0x02 && r.remaining() >= 2) {
      const count = r.readU16LE();
      const max = count > 256 ? 256 : count;
      for (let i = 0; i < max; i++) {
        if (r.remaining() < Datasets.dataTypeSize(out.dataType)) {
          break;
        }
        out.enumValues.push(Datasets.readNumericByType(r, out.dataType));
      }
    }
    return out;
  }

  /** GetDevicePropValue：单值数据集（数值型 / 字符串） */
  static parsePropValue(buf: ArrayBuffer): PropDescParsed {
    const out = new PropDescParsed();
    const u8 = Datasets.toUint8(buf);
    const total = u8.length;
    if (total <= 0) {
      return out;
    }
    const r = ByteReader.fromUint8(u8);
    if (total === 1) {
      out.currentValue = r.readU8();
      out.dataType = PtpDataType.UINT8;
      return out;
    }
    // PTP-STR 精确匹配：u8 字符数(含 null)×2 + 1 === 总长（标准数值宽度下无假阳性）
    const first = u8[0];
    if (first > 0 && first * 2 + 1 === total) {
      out.isString = true;
      out.currentString = r.readPtpString();
      return out;
    }
    out.currentValue = Datasets.readNumericByLength(r, total);
    return out;
  }

  private static dataTypeSize(dataType: number): number {
    switch (dataType) {
      case PtpDataType.INT8:
      case PtpDataType.UINT8:
        return 1;
      case PtpDataType.INT16:
      case PtpDataType.UINT16:
        return 2;
      case PtpDataType.INT32:
      case PtpDataType.UINT32:
        return 4;
      case PtpDataType.INT64:
      case PtpDataType.UINT64:
        return 8;
      default:
        return 1;
    }
  }

  private static readNumericByLength(r: ByteReader, len: number): number {
    if (len === 1) {
      return r.readU8();
    }
    if (len === 2) {
      return r.readU16LE();
    }
    if (len === 4) {
      return r.readU32LE();
    }
    if (len === 8) {
      return r.readU64LE();
    }
    r.skip(len);
    return 0;
  }

  /** 按数据类型读取单值（小端） */
  static readNumericByType(r: ByteReader, dataType: number): number {
    switch (dataType) {
      case PtpDataType.INT8: {
        const v = r.readU8();
        return v > 127 ? v - 256 : v;
      }
      case PtpDataType.UINT8:
        return r.readU8();
      case PtpDataType.INT16: {
        const v16 = r.readU16LE();
        return v16 > 32767 ? v16 - 65536 : v16;
      }
      case PtpDataType.UINT16:
        return r.readU16LE();
      case PtpDataType.INT32: {
        const v32 = r.readU32LE();
        return v32 > 2147483647 ? v32 - 4294967296 : v32;
      }
      case PtpDataType.UINT32:
        return r.readU32LE();
      case PtpDataType.INT64:
      case PtpDataType.UINT64:
        return r.readU64LE();
      default:
        return 0;
    }
  }

  /** ARRAY_OF_UINT16（小端）：u32 count + N × u16 */
  static readU16Array(r: ByteReader): Array<number> {
    const out: Array<number> = [];
    if (r.remaining() < 4) {
      return out;
    }
    const count = r.readU32LE();
    const capped = count > 4096 ? 4096 : count;
    for (let i = 0; i < capped; i++) {
      if (r.remaining() < 2) {
        break;
      }
      out.push(r.readU16LE());
    }
    return out;
  }

  /** ARRAY_OF_UINT32（小端）：u32 count + N × u32 */
  static readU32Array(r: ByteReader): Array<number> {
    const out: Array<number> = [];
    if (r.remaining() < 4) {
      return out;
    }
    const count = r.readU32LE();
    const capped = count > 4096 ? 4096 : count;
    for (let i = 0; i < capped; i++) {
      if (r.remaining() < 4) {
        break;
      }
      out.push(r.readU32LE());
    }
    return out;
  }

  /** 从原始字节中提取 JPEG（定位 SOI 0xFFD8 至 EOI 0xFFD9，兼容厂商取景头） */
  static extractJpeg(buf: ArrayBuffer): ArrayBuffer | undefined {
    const u8 = Datasets.toUint8(buf);
    let soi = -1;
    for (let i = 0; i < u8.length - 1; i++) {
      if (u8[i] === 0xFF && u8[i + 1] === 0xD8) {
        soi = i;
        break;
      }
    }
    if (soi < 0) {
      return undefined;
    }
    for (let j = soi + 2; j < u8.length - 1; j++) {
      if (u8[j] === 0xFF && u8[j + 1] === 0xD9) {
        const len = j + 2 - soi;
        const ab = new ArrayBuffer(len);
        new Uint8Array(ab).set(u8.slice(soi, j + 2));
        return ab;
      }
    }
    // 未找到 EOI，返回 SOI 之后全部数据（部分相机流式返回）
    const rest = u8.length - soi;
    const ab2 = new ArrayBuffer(rest);
    new Uint8Array(ab2).set(u8.slice(soi));
    return ab2;
  }

  static toUint8(buf: ArrayBuffer): Uint8Array {
    return new Uint8Array(buf, 0, buf.byteLength);
  }
}
