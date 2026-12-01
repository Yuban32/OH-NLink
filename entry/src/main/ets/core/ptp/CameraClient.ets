import { ByteReader } from '../util/ByteReader';
import { Datasets, DeviceInfoParsed, ObjectInfoParsed, PropDescParsed, StorageInfoParsed } from './Datasets';
import { NikonOps } from './NikonVendor';
import { PacketCodec } from './PacketCodec';
import { PtpOpcode, PtpPropCode, PtpResponseCode, responseCodeText } from './PtpConstants';
import { PtpResult, PtpSession } from './PtpSession';
import { Logger } from '../util/Logger';

const TAG: string = 'CameraClient';

/**
 * PTP 业务语义层（docs/02 第 2 节）：把操作码封装为类型化 API。
 * 厂商私有 opcode 一律先经 hasOp 能力校验（GetDeviceInfo 返回的 OperationsSupported），
 * 不支持时抛错，不会盲发。
 */
export class CameraClient {
  private session: PtpSession;
  private deviceInfo: DeviceInfoParsed | undefined = undefined;

  constructor(session: PtpSession) {
    this.session = session;
  }

  /** 是否支持某操作码（GetDeviceInfo 完成后可用） */
  hasOp(op: number): boolean {
    return this.deviceInfo !== undefined && this.deviceInfo.operationsSupported.indexOf(op) >= 0;
  }

  getDeviceInfoCache(): DeviceInfoParsed | undefined {
    return this.deviceInfo;
  }

  async getDeviceInfo(): Promise<DeviceInfoParsed> {
    const r = await this.session.execute(PtpOpcode.GET_DEVICE_INFO, [], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetDeviceInfo 无数据');
    }
    this.deviceInfo = Datasets.parseDeviceInfo(r.data);
    return this.deviceInfo;
  }

  /** 打开会话（标准 PTP：OpenSession 的 TransactionID 为 0，会话内后续操作从 1 递增） */
  async openSession(sessionId: number = 1): Promise<void> {
    this.session.resetTransactionId();
    const r = await this.session.execute(PtpOpcode.OPEN_SESSION, [sessionId], false);
    // 0x201E SessionAlreadyOpen：相机残留会话（上次连接未优雅断开），视为已打开继续
    // （竞品基准实现同款容错）
    if (r.responseCode !== PtpResponseCode.OK &&
      r.responseCode !== PtpResponseCode.SESSION_ALREADY_OPEN) {
      throw new Error(responseCodeText(r.responseCode));
    }
  }

  async closeSession(): Promise<void> {
    try {
      await this.session.execute(PtpOpcode.CLOSE_SESSION, [], false);
    } catch (e) {
      // 关闭失败不阻断断开流程
    }
  }

  async getStorageIds(): Promise<Array<number>> {
    const r = await this.session.execute(PtpOpcode.GET_STORAGE_IDS, [], true);
    this.checkOk(r);
    if (r.data === undefined) {
      return [];
    }
    return Datasets.readU32Array(new ByteReader(r.data));
  }

  async getStorageInfo(storageId: number): Promise<StorageInfoParsed> {
    const r = await this.session.execute(PtpOpcode.GET_STORAGE_INFO, [storageId], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetStorageInfo 无数据');
    }
    return Datasets.parseStorageInfo(r.data);
  }

  async getObjectHandles(storageId: number): Promise<Array<number>> {
    const r = await this.session.execute(PtpOpcode.GET_OBJECT_HANDLES, [storageId, 0, 0], true);
    this.checkOk(r);
    if (r.data === undefined) {
      return [];
    }
    return Datasets.readU32Array(new ByteReader(r.data));
  }

  async getObjectInfo(handle: number): Promise<ObjectInfoParsed> {
    const r = await this.session.execute(PtpOpcode.GET_OBJECT_INFO, [handle], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetObjectInfo 无数据');
    }
    return Datasets.parseObjectInfo(r.data);
  }

  async getThumb(handle: number): Promise<ArrayBuffer> {
    const r = await this.session.execute(PtpOpcode.GET_THUMB, [handle], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetThumb 无数据');
    }
    return r.data;
  }

  async getObject(handle: number): Promise<ArrayBuffer> {
    const r = await this.session.execute(PtpOpcode.GET_OBJECT, [handle], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetObject 无数据');
    }
    return r.data;
  }

  async getObjectPartial(handle: number, offset: number, maxBytes: number): Promise<ArrayBuffer> {
    const r = await this.session.execute(PtpOpcode.GET_PARTIAL_OBJECT, [handle, offset, maxBytes], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetPartialObject 无数据');
    }
    return r.data;
  }

  async getPropDesc(propCode: number): Promise<PropDescParsed> {
    const r = await this.session.execute(PtpOpcode.GET_DEVICE_PROP_DESC, [propCode], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetDevicePropDesc 无数据');
    }
    // 诊断：头部 64B 原始 hex（default/current 槽位在前部；枚举表不打避免刷屏）
    const headLen = r.data.byteLength < 64 ? r.data.byteLength : 64;
    Logger.debug(TAG, 'PropDesc 0x' + propCode.toString(16) + ' 头部: ' +
      PacketCodec.toHexString(new Uint8Array(r.data, 0, headLen)));
    return Datasets.parsePropDesc(r.data);
  }

  async getPropValue(propCode: number): Promise<PropDescParsed> {
    const r = await this.session.execute(PtpOpcode.GET_DEVICE_PROP_VALUE, [propCode], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetDevicePropValue 无数据');
    }
    return Datasets.parsePropValue(r.data);
  }

  /** 便捷：读取属性描述（含当前值，docs/02 §2 的 getProp(code)） */
  async getProp(propCode: number): Promise<PropDescParsed> {
    return this.getPropDesc(propCode);
  }

  async getBatteryLevel(): Promise<number> {
    const desc = await this.getPropDesc(PtpPropCode.BATTERY_LEVEL);
    return desc.currentValue;
  }

  /** 标准拍摄（写入存储卡）；响应非 OK 抛错（此前未校验，被拒时页面仍提示"已拍摄"） */
  async capture(): Promise<PtpResult> {
    const r = await this.session.execute(PtpOpcode.INITIATE_CAPTURE, [0, 0], false);
    this.checkOk(r);
    return r;
  }

  /** 拍摄并写卡（尼康扩展 0x9207，取景/非取景态均可用；竞品主快门入口，响应码判定） */
  async captureRecInMedia(): Promise<PtpResult> {
    // BUG1：零参调用部分固件回 0x2006 参数不支持；补参 [1,0]（参数0=目标存储，
    // 1=默认存储卡；参数1=对象格式，0=任意——libgphoto2 capture2 惯例）。
    // 写卡需等机械快门/缓冲，偶发 0x2019 DeviceBusy：重试 3 次间隔 300ms（对齐 startLiveView）
    let lastR: PtpResult | undefined = undefined;
    for (let attempt = 0; attempt < 3; attempt++) {
      const r = await this.session.execute(NikonOps.CAPTURE_REC_IN_MEDIA, [1, 0], false);
      if (r.responseCode === PtpResponseCode.OK) {
        return r;
      }
      lastR = r;
      if (r.responseCode !== PtpResponseCode.DEVICE_BUSY) {
        break; // 非 DeviceBusy（如 0x2006/0xA004）重试无意义，交由阶梯落下一级
      }
      await CameraClient.delay(300);
    }
    throw new Error(responseCodeText(lastR === undefined ? PtpResponseCode.GENERAL_ERROR : lastR.responseCode));
  }

  /** 实时取景中拍摄（暂存 SDRAM，尼康扩展 0x90C0） */
  async captureInSdram(): Promise<PtpResult> {
    if (!this.hasOp(NikonOps.CAPTURE_REC_IN_SDRAM)) {
      throw new Error('相机不支持 SDRAM 拍摄');
    }
    // 连拍/缓冲未清时偶发 0x2019 DeviceBusy：重试 3 次间隔 300ms（对齐 startLiveView）
    let lastR: PtpResult | undefined = undefined;
    for (let attempt = 0; attempt < 3; attempt++) {
      const r = await this.session.execute(NikonOps.CAPTURE_REC_IN_SDRAM, [], false);
      if (r.responseCode === PtpResponseCode.OK) {
        return r;
      }
      lastR = r;
      if (r.responseCode !== PtpResponseCode.DEVICE_BUSY) {
        break;
      }
      await CameraClient.delay(300);
    }
    throw new Error(responseCodeText(lastR === undefined ? PtpResponseCode.GENERAL_ERROR : lastR.responseCode));
  }

  /** 点按对焦：AfDrive（尼康扩展 0x90C1，Z50II 已广播） */
  async afDrive(): Promise<PtpResult> {
    if (!this.hasOp(NikonOps.AF_DRIVE)) {
      throw new Error('相机不支持 AfDrive');
    }
    return this.session.execute(NikonOps.AF_DRIVE, [], false);
  }

  async startLiveView(): Promise<PtpResult> {
    // 尼康惯例不广播 StartLiveView 但通常可执行，参照 digiCamControl 不做 hasOp 门控，
    // 由响应码判定成败；真机常先回 0x2019 DeviceBusy（取景子系统启动中），
    // 参照竞品"重发 + 静默期"策略：最多 3 次，间隔 300ms
    let lastR: PtpResult | undefined = undefined;
    for (let attempt = 0; attempt < 3; attempt++) {
      const r = await this.session.execute(NikonOps.START_LIVE_VIEW, [], false);
      if (r.responseCode === PtpResponseCode.OK) {
        return r;
      }
      lastR = r;
      if (r.responseCode !== PtpResponseCode.DEVICE_BUSY) {
        break; // 非 DeviceBusy（如拒绝/模式不允许）重试无意义
      }
      await CameraClient.delay(300);
    }
    throw new Error(responseCodeText(lastR === undefined ? PtpResponseCode.GENERAL_ERROR : lastR.responseCode));
  }

  async endLiveView(): Promise<PtpResult> {
    if (!this.hasOp(NikonOps.END_LIVE_VIEW)) {
      // 不支持 EndLiveView 的固件视为无需显式关闭
      const ok = new PtpResult();
      ok.responseCode = PtpResponseCode.OK;
      return ok;
    }
    return this.session.execute(NikonOps.END_LIVE_VIEW, [], false);
  }

  /** 取一帧实时取景 JPEG（数据含厂商头，已定位 SOI 截取；尼康扩展 0x9203，Z50II 已广播） */
  async getLiveViewFrame(): Promise<ArrayBuffer> {
    const r = await this.session.execute(NikonOps.GET_LIVE_VIEW_IMAGE, [], true);
    this.checkOk(r);
    if (r.data === undefined) {
      throw new Error('GetLiveViewImage 无数据');
    }
    const jpeg = Datasets.extractJpeg(r.data);
    if (jpeg === undefined) {
      throw new Error('取景数据中未找到 JPEG');
    }
    return jpeg;
  }

  private checkOk(r: PtpResult): void {
    if (r.responseCode !== PtpResponseCode.OK) {
      throw new Error(responseCodeText(r.responseCode));
    }
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}
