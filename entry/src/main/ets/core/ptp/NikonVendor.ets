/**
 * 尼康厂商扩展常量。
 * 语义映射依据竞品基准实现（尼康官方 App 逆向 + 真机全天日志）与 libgphoto2 互证
 * （docs/03 §7 记录 #5）。
 * Z50II V1.11 USB(WPD/MTP) 广播实测（2026-11-29，docs/03 §7 记录 #1）：
 *   已广播：0x90C0 0x90C1 0x9201 0x9202 0x9203 0x9204 0x9205 等；
 *   按 libgphoto2/竞品映射即 InitiateCaptureRecInSdram / AfDrive /
 *   StartLiveView / EndLiveView / GetLiveViewImage / MfDrive / ChangeAfArea，
 *   与"0x9200 GetPreviewImg 未广播"相互印证（取景码整体 +1，此前 -1 误映射已修正）。
 * PTP/IP（Wi-Fi）通道广播列表以运行时 GetDeviceInfo 为准（连接时打印日志核对）。
 */
export class NikonOps {
  /** StartLiveView（开启实时取景）— 尼康惯例不广播也照发（digiCamControl 同策略），以响应码判定 */
  static readonly START_LIVE_VIEW: number = 0x9201;
  /** EndLiveView（关闭实时取景） */
  static readonly END_LIVE_VIEW: number = 0x9202;
  /** GetLiveViewImage（取一帧取景 JPEG，数据含厂商头，需定位 SOI 截取） */
  static readonly GET_LIVE_VIEW_IMAGE: number = 0x9203;
  /** MfDrive（手动对焦驱动，Phase 2） */
  static readonly MF_DRIVE: number = 0x9204;
  /** ChangeAfArea（改变对焦区域，Phase 2 候选） */
  static readonly CHANGE_AF_AREA: number = 0x9205;
  /** AfDrive（点按对焦：自动对焦驱动） */
  static readonly AF_DRIVE: number = 0x90C1;
  /** InitiateCaptureRecInSdram（实时取景中拍摄，暂存 SDRAM） */
  static readonly CAPTURE_REC_IN_SDRAM: number = 0x90C0;
  /** InitiateCaptureRecInMedia（拍摄并写卡，取景/非取景态均可用；竞品主快门入口） */
  static readonly CAPTURE_REC_IN_MEDIA: number = 0x9207;
}

/**
 * 尼康私有事件码（竞品真机互证：SDRAM 拍摄后相机上报的是这两个私有事件，
 * 标准 0x4002/0x400D 在部分机型上延迟或不来）。
 */
export class NikonEvents {
  /** ObjectAddedInSDRAM：param1 = 新对象句柄；0xFFFF0001 表示无句柄（NEF+JPEG 双拍等场景） */
  static readonly OBJECT_ADDED_IN_SDRAM: number = 0xC101;
  /** CaptureCompleteRecInSdram：SDRAM 拍摄完成 */
  static readonly CAPTURE_COMPLETE_REC_IN_SDRAM: number = 0xC102;
  /** 尼康事件 param1 的"无句柄"哨兵值 */
  static readonly HANDLE_NONE: number = 0xFFFF0001;
}

/**
 * 尼康私有属性码占位。
 * EV 等属性在真机验证 DevicePropsSupported 后补充（docs/03 第 4 节）。
 */
export class NikonProps {
  /** 占位：暂未确认的尼康私有属性一律不预置，避免误读 */
}
