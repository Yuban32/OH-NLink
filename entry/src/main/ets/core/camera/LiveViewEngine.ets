import { image } from '@kit.ImageKit';
import { CameraClient } from '../ptp/CameraClient';
import { Logger } from '../util/Logger';

const TAG: string = 'LiveViewEngine';
/** 在途解码并发上限：防止解码慢于拉流时 PixelMap 无界堆积（约 3MB/帧） */
const MAX_DECODING: number = 2;
/** 实测帧率打点周期（ms） */
const STAT_MS: number = 5000;

/** 取景帧率档位（docs/02 第 6 节：高/中/省电） */
export enum LiveViewFps {
  LOW = 10,
  MID = 15,
  HIGH = 24
}

/**
 * 实时取景引擎（docs/02 第 6 节；2026-11-30 延迟/帧稳定优化，docs/03 记录 #8）：
 * - 拉流与解码流水线化：帧字节一到立即放行下一帧拉取，解码异步并行
 *   （旧版解码完成后才允许拉下一帧，解码时间串行叠加在每帧周期里）
 * - 帧序号守卫：解码完成晚于更新帧的旧帧直接丢弃，画面永不回跳
 * - generation 守卫：stop/start 循环（断线重连自动恢复）间迟到的旧会话帧不污染新会话
 * - 在途解码上限 MAX_DECODING：解码堆积时丢新帧字节，内存有界
 * - 每 STAT_MS 打点实测上屏帧率（真机延迟/帧率调参依据）
 * - Nagle/延迟 ACK 尖刺由传输层 TCPNoDelay 消除（WifiTransport）
 * - 退出页面 / onBackground / 意外断线必须调用 stop()（相机侧 EndLiveView）
 */
@ObservedV2
export class LiveViewEngine {
  /** 当前取景帧（Image 组件直接绑定） */
  @Trace currentFrame: image.PixelMap | undefined = undefined;
  @Trace running: boolean = false;
  private client: CameraClient;
  private timerId: number = -1;
  private fetching: boolean = false;
  private fps: LiveViewFps = LiveViewFps.MID;
  private generation: number = 0;     // start/stop 会话代号（重连自动恢复时递增）
  private nextSeq: number = 0;        // 本会话已发起的拉帧序号
  private shownSeq: number = 0;       // 本会话已上屏的最大帧序号
  private decodingCount: number = 0;  // 在途解码数
  private statFrames: number = 0;     // 统计周期内上屏帧数
  private statStart: number = 0;      // 统计周期起点（0 = 待首帧激活）
  private frameW: number = 0;         // 最近日志的帧宽（0 = 本会话未记录过）
  private frameH: number = 0;         // 最近日志的帧高

  constructor(client: CameraClient) {
    this.client = client;
  }

  setFps(fps: LiveViewFps): void {
    this.fps = fps;
    if (this.timerId !== -1) {
      this.restartTimer();
    }
  }

  async start(): Promise<void> {
    if (this.running) {
      return;
    }
    this.generation += 1;
    this.nextSeq = 0;
    this.shownSeq = 0;
    this.statFrames = 0;
    this.statStart = 0;
    this.frameW = 0;
    this.frameH = 0;
    await this.client.startLiveView();
    this.running = true;
    this.restartTimer();
  }

  async stop(): Promise<void> {
    if (!this.running) {
      return;
    }
    this.running = false;
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    try {
      await this.client.endLiveView();
    } catch (e) {
      // 停流失败不阻断退出（连接可能已断开）
    }
    const old = this.currentFrame;
    this.currentFrame = undefined;
    if (old !== undefined) {
      old.release();
    }
  }

  private restartTimer(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
    }
    const intervalMs = Math.floor(1000 / this.fps);
    this.timerId = setInterval(() => {
      this.pullFrame();
    }, intervalMs);
  }

  private pullFrame(): void {
    if (this.fetching || !this.running) {
      return; // 上一帧字节未到则跳过节拍（拉流层背压，不堆请求）
    }
    this.fetching = true;
    this.nextSeq += 1;
    const seq: number = this.nextSeq;
    const gen: number = this.generation;
    this.client.getLiveViewFrame().then((jpeg: ArrayBuffer): void => {
      // 字节已到手：立即放行下一帧拉取，解码交给异步流水线
      this.fetching = false;
      this.decodeFrame(jpeg, seq, gen);
    }).catch((e: Error): void => {
      this.fetching = false;
      // 解码 API 可能抛非 Error 对象，errText 兜底避免日志出现 "undefined"
      Logger.debug(TAG, '取景帧失败: ' + Logger.errText(e));
    });
  }

  private decodeFrame(jpeg: ArrayBuffer, seq: number, gen: number): void {
    if (gen !== this.generation || !this.running) {
      return; // 会话已更换（重连）或已停流，丢弃
    }
    if (this.decodingCount >= MAX_DECODING) {
      return; // 解码已堆积：丢帧字节保内存有界
    }
    this.decodingCount += 1;
    let source: image.ImageSource;
    try {
      source = image.createImageSource(jpeg);
    } catch (e) {
      this.decodingCount -= 1;
      Logger.debug(TAG, '取景帧解码源创建失败: ' + Logger.errText(e));
      return;
    }
    source.createPixelMap().then((pm: image.PixelMap): void => {
      source.release();
      this.decodingCount -= 1;
      if (gen !== this.generation || !this.running) {
        // 解码期间已停流或换会话，直接丢弃该帧
        pm.release();
        return;
      }
      if (seq <= this.shownSeq) {
        // 迟到的旧帧：更新的帧已上屏，丢弃避免画面回跳
        pm.release();
        return;
      }
      this.shownSeq = seq;
      this.onFrameShown();
      const old = this.currentFrame;
      this.currentFrame = pm;
      if (old !== undefined) {
        old.release();
      }
      this.logFrameSize(pm);
    }).catch((e: Error): void => {
      source.release();
      this.decodingCount -= 1;
      Logger.debug(TAG, '取景帧解码失败: ' + Logger.errText(e));
    });
  }

  /**
   * 帧尺寸/比例变化日志（docs/03 记录 #9）：取景画面按相机送出的比例自动适应
   * （渲染层 ImageFit.Contain），本日志让"相机当前送的是什么比例"可观测——
   * 真机联调时切换相机侧比例/模式，看此日志即可确认 0x9203 实际送出的尺寸。
   */
  private logFrameSize(pm: image.PixelMap): void {
    pm.getImageInfo().then((info: image.ImageInfo): void => {
      const w: number = info.size.width;
      const h: number = info.size.height;
      if (w === this.frameW && h === this.frameH) {
        return; // 尺寸未变不打日志（每帧都会调，但仅在变化时输出）
      }
      this.frameW = w;
      this.frameH = h;
      Logger.info(TAG, '取景帧尺寸: ' + w + '×' + h + '（比例 ' + LiveViewEngine.aspectLabel(w, h) + '）');
    }).catch((): void => {
      // 帧已被下一帧替换释放：尺寸探测失败忽略，下一帧会重试
    });
  }

  /** 比例标签：命中常见比例（1% 容差）输出 W:H，否则输出两位小数 */
  private static aspectLabel(w: number, h: number): string {
    if (w <= 0 || h <= 0) {
      return '未知';
    }
    const r: number = w / h;
    const knownW: number[] = [1, 5, 4, 3, 16, 16, 21];
    const knownH: number[] = [1, 4, 3, 2, 9, 10, 9];
    for (let i = 0; i < knownW.length; i++) {
      const kr: number = knownW[i] / knownH[i];
      if (Math.abs(r - kr) / kr < 0.01) {
        return knownW[i] + ':' + knownH[i];
      }
    }
    return r.toFixed(2);
  }

  /** 上屏一帧后累计统计，每 STAT_MS 输出一次实测上屏帧率 */
  private onFrameShown(): void {
    this.statFrames += 1;
    if (this.statStart === 0) {
      this.statStart = Date.now();
      return;
    }
    const now: number = Date.now();
    const elapsed: number = now - this.statStart;
    if (elapsed >= STAT_MS) {
      Logger.info(TAG, '实测上屏帧率: ' + (this.statFrames * 1000 / elapsed).toFixed(1)
        + ' fps（档位 ' + this.fps + '）');
      this.statFrames = 0;
      this.statStart = now;
    }
  }
}
