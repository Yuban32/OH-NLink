/** PTP/IP 包类型码（u32 小端帧头；ISO 15740 / libgphoto2 ptpip.c，docs/03 §2、§7 记录 #3） */
export class PtpPacketType {
  static readonly INIT_CMD_REQUEST: number = 0x0001;
  static readonly INIT_CMD_ACK: number = 0x0002;
  static readonly INIT_EVT_REQUEST: number = 0x0003;
  static readonly INIT_EVT_ACK: number = 0x0004;
  static readonly INIT_CMD_FAIL: number = 0x0005;
  static readonly OP_REQUEST: number = 0x0006;
  static readonly OP_RESPONSE: number = 0x0007;
  static readonly EVENT: number = 0x0008;
  static readonly DATA_START: number = 0x0009;
  static readonly DATA: number = 0x000A;
  static readonly CANCEL: number = 0x000B;
  static readonly DATA_END: number = 0x000C;
  static readonly PROBE_REQUEST: number = 0x000D;
  static readonly PROBE_RESPONSE: number = 0x000E;
}

/** 标准 PTP 操作码（ISO 15740） */
export class PtpOpcode {
  static readonly GET_DEVICE_INFO: number = 0x1001;
  static readonly OPEN_SESSION: number = 0x1002;
  static readonly CLOSE_SESSION: number = 0x1003;
  static readonly GET_STORAGE_IDS: number = 0x1004;
  static readonly GET_STORAGE_INFO: number = 0x1005;
  static readonly GET_OBJECT_HANDLES: number = 0x1007;
  static readonly GET_OBJECT_INFO: number = 0x1008;
  static readonly GET_OBJECT: number = 0x1009;
  static readonly GET_THUMB: number = 0x100A;
  static readonly INITIATE_CAPTURE: number = 0x100E;
  static readonly GET_DEVICE_PROP_DESC: number = 0x1014;
  static readonly GET_DEVICE_PROP_VALUE: number = 0x1015;
  static readonly SET_DEVICE_PROP_VALUE: number = 0x1016;
  static readonly GET_PARTIAL_OBJECT: number = 0x101B;
}

/** 标准 PTP 事件码 */
export class PtpEventCode {
  static readonly OBJECT_ADDED: number = 0x4002;
  static readonly OBJECT_REMOVED: number = 0x4003;
  static readonly STORE_ADDED: number = 0x4004;
  static readonly STORE_REMOVED: number = 0x4005;
  static readonly DEVICE_PROP_CHANGED: number = 0x4006;
  static readonly CAPTURE_COMPLETE: number = 0x400D;
  static readonly STORE_FULL: number = 0x400A;
}

/** 标准 PTP 响应码 */
export class PtpResponseCode {
  static readonly OK: number = 0x2001;
  static readonly GENERAL_ERROR: number = 0x2002;
  static readonly SESSION_NOT_OPEN: number = 0x2003;
  static readonly INVALID_PARAMETER: number = 0x2013;
  static readonly NO_THUMBNAIL: number = 0x2017;
  static readonly ACCESS_DENIED: number = 0x2005;
  static readonly PARAMETER_NOT_SUPPORTED: number = 0x2006;
  static readonly DEVICE_BUSY: number = 0x2019;
  static readonly SESSION_ALREADY_OPEN: number = 0x201E;
  static readonly SELF_TEST_FAILED: number = 0x2020;
  /** 尼康私有：相机当前状态不允许该操作（模式拨盘位置 / 停留在回放或菜单界面） */
  static readonly NIKON_INVALID_STATUS: number = 0xA004;
  /** 尼康私有：相机未处于实时取景状态 */
  static readonly NIKON_NOT_LIVE_VIEW: number = 0xA00B;
}

/** PTP 数据类型码（DevicePropDesc / 属性值） */
export class PtpDataType {
  static readonly INT8: number = 0x0001;
  static readonly UINT8: number = 0x0002;
  static readonly INT16: number = 0x0003;
  static readonly UINT16: number = 0x0004;
  static readonly INT32: number = 0x0005;
  static readonly UINT32: number = 0x0006;
  static readonly INT64: number = 0x0007;
  static readonly UINT64: number = 0x0008;
  static readonly STR: number = 0xFFFF;
}

/** 标准设备属性码 */
export class PtpPropCode {
  static readonly BATTERY_LEVEL: number = 0x5001;
  static readonly WHITE_BALANCE: number = 0x5005;
  static readonly F_NUMBER: number = 0x5007;
  /** 焦距（标准 FocalLength；整数 mm 约定，单位待真机标定，docs/03） */
  static readonly FOCAL_LENGTH: number = 0x5008;
  /** 对焦模式（标准属性码；尼康真机枚举文本形态待真机验证，docs/03 §7） */
  static readonly FOCUS_MODE: number = 0x500A;
  static readonly EXPOSURE_TIME: number = 0x500D;
  static readonly EXPOSURE_PROGRAM_MODE: number = 0x500E;
  static readonly EXPOSURE_INDEX: number = 0x500F;
  static readonly EXPOSURE_BIAS: number = 0x5010;
}

/** 标准 PTP 对象格式码（扩展名优先用于分类，此表用于展示与过滤） */
export class PtpObjectFormat {
  static readonly UNDEFINED: number = 0x3000;
  static readonly ASSOCIATION: number = 0x3001;
  static readonly AVI: number = 0x300A;
  static readonly MPEG: number = 0x300B;
  static readonly QT: number = 0x300D;
  static readonly EXIF_JPEG: number = 0x3801;
  static readonly TIFF_EP: number = 0x3802;
}

/** PTP 存储类型码 */
export class PtpStorageType {
  static readonly FIXED_RAM: number = 0x0001;
  static readonly REMOVABLE_RAM: number = 0x0002;
  static readonly FIXED_ROM: number = 0x0003;
  static readonly REMOVABLE_ROM: number = 0x0004;
}

/** 响应码转可读文本 */
export function responseCodeText(code: number): string {
  switch (code) {
    case PtpResponseCode.OK:
      return 'OK';
    case PtpResponseCode.GENERAL_ERROR:
      return '相机返回一般错误';
    case PtpResponseCode.SESSION_NOT_OPEN:
      return '会话未打开';
    case PtpResponseCode.ACCESS_DENIED:
      return '相机拒绝访问（当前模式可能不支持该操作）';
    case PtpResponseCode.PARAMETER_NOT_SUPPORTED:
      return '参数不支持';
    case PtpResponseCode.DEVICE_BUSY:
      return '相机忙';
    case PtpResponseCode.INVALID_PARAMETER:
      return '参数无效';
    case PtpResponseCode.SESSION_ALREADY_OPEN:
      return '会话已打开';
    case PtpResponseCode.NO_THUMBNAIL:
      return '无缩略图';
    case PtpResponseCode.NIKON_INVALID_STATUS:
      return '相机状态不允许该操作（请检查模式拨盘，勿停留在回放/菜单界面）';
    case PtpResponseCode.NIKON_NOT_LIVE_VIEW:
      return '相机未处于实时取景状态';
    default:
      return '相机返回 0x' + code.toString(16).padStart(4, '0');
  }
}
