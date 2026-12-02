import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { wifiManager } from '@kit.ConnectivityKit';
import { CameraClient } from '../ptp/CameraClient';
import { DeviceInfoParsed } from '../ptp/Datasets';
import { NikonOps } from '../ptp/NikonVendor';
import { InitCommandAckData } from '../ptp/PacketCodec';
import { PtpEventCode } from '../ptp/PtpConstants';
import { PtpEvent, PtpResult, PtpSession } from '../ptp/PtpSession';
import { WifiTransport } from '../transport/WifiTransport';
import { CameraInfoModel, CameraTarget, ConnState, PreviewQuality } from '../../model/CameraTypes';
import { GuidUtil } from '../util/GuidUtil';
import { Logger } from '../util/Logger';
import { LiveViewEngine, LiveViewFps } from './LiveViewEngine';
import { ObjectStore } from './ObjectStore';
import { AppSettings } from '../util/AppSettings';

const TAG: string = 'CameraConnection';
const PREF_NAME: string = 'lens_bridge';
const PREF_KEY_GUID: string = 'ptp_guid';
const FRIENDLY_NAME: string = 'LensBridge';
const RECONNECT_MAX_RETRY: number = 3;
const RECONNECT_BACKOFF_BASE_MS: number = 1000;
/** PTP/IP 服务端口（ISO 15740 公开协议约定） */
const PTP_IP_PORT: number = 15740;
/** InitCommandAck → 事件通道建链的稳定等待（竞品真机全天统计：成功全部发生在 ≥650ms 轮次，0ms 立即建链从未成功） */
const EVENT_SETTLE_MS: number = 650;
/** 空闲保活间隔（命令通道 PING；竞品基准实现 20s 同款） */
const KEEPALIVE_INTERVAL_MS: number = 20000;

/**
 * 相机连接状态机（docs/02 第 4 节）：
 * Idle → Probing → Handshaking → Ready ⇄ LiveViewActive；
 * 意外断线 → Reconnecting（自动重试 3 次退避）→ Error(reason)。
 *
 * - @ObservedV2 单例，页面经 getInstance() 共享；状态/引擎/影库均 @Trace 供 UI 绑定
 * - 事件通道事件（ObjectAdded/CaptureComplete/DevicePropChanged）经本类分发给页面
 * - GUID：cryptoFramework 随机生成一次并持久化到 Preferences（docs/02 第 1 节）
 * - 候选地址：DHCP 网关 / 本机 IP 推导网关优先，固定 192.168.125.1 兜底（docs/03 记录 #2）
 */
@ObservedV2
export class CameraConnection {
  private static instance: CameraConnection | undefined = undefined;

  static getInstance(): CameraConnection {
    if (CameraConnection.instance === undefined) {
      CameraConnection.instance = new CameraConnection();
    }
    return CameraConnection.instance;
  }

  // ---- UI 绑定状态 ----
  @Trace state: ConnState = ConnState.Idle;
  @Trace stateReason: string = '';
  @Trace liveView: LiveViewEngine | undefined = undefined;
  @Trace gallery: ObjectStore | undefined = undefined;
  readonly cameraInfo: CameraInfoModel = new CameraInfoModel();
  /** Navigation 根路由栈（Index 页 Navigation 绑定；勿经 AppStorage/@Provide 传递） */
  readonly navStack: NavPathStack = new NavPathStack();

  private context: common.UIAbilityContext | undefined = undefined;
  private transport: WifiTransport | undefined = undefined;
  private session: PtpSession | undefined = undefined;
  private client: CameraClient | undefined = undefined;
  private cameraEventListener: ((ev: PtpEvent) => void) | undefined = undefined;
  private lastHost: string = '';
  private lastPort: number = PTP_IP_PORT;
  private intentionalClose: boolean = false;
  private reconnecting: boolean = false;
  private keepAliveTimer: number = -1;
  /** 取景帧率档位（@Trace：设置页签菜单行实时显示当前档位） */
  @Trace prefFps: number = LiveViewFps.MID;
  /** 大图预览质量档位（@Trace：设置页菜单行实时显示当前档位） */
  @Trace previewQuality: number = PreviewQuality.MEDIUM;
  /** 意外断线前处于取景：重连成功后自动恢复取景 */
  private resumeLiveViewAfterReconnect: boolean = false;

  /** EntryAbility.onCreate 注入上下文（Preferences 持久化 GUID 用） */
  init(context: common.UIAbilityContext): void {
    this.context = context;
    this.loadRuntimePrefs();
  }

  /** 取景帧率档位（内存值，供设置页显示） */
  getLiveViewFps(): number {
    return this.prefFps;
  }

  /** 设置取景帧率档位：即时生效并持久化 */
  async setLiveViewFps(fps: number): Promise<void> {
    this.prefFps = fps;
    const engine = this.liveView;
    if (engine !== undefined) {
      engine.setFps(fps);
    }
    const ctx = this.context;
    if (ctx !== undefined) {
      await AppSettings.putNumber(ctx, AppSettings.KEY_LIVE_VIEW_FPS, fps);
    }
  }

  /** 读取运行期偏好（取景帧率档位 / 预览质量档位 / 日志开关） */
  private loadRuntimePrefs(): void {
    const ctx = this.context;
    if (ctx === undefined) {
      return;
    }
    AppSettings.getNumber(ctx, AppSettings.KEY_LIVE_VIEW_FPS, LiveViewFps.MID).then((v: number): void => {
      if (v === LiveViewFps.LOW || v === LiveViewFps.MID || v === LiveViewFps.HIGH) {
        this.prefFps = v;
      }
    });
    AppSettings.getNumber(ctx, AppSettings.KEY_PREVIEW_QUALITY, PreviewQuality.MEDIUM).then((v: number): void => {
      if (v === PreviewQuality.LOW || v === PreviewQuality.MEDIUM ||
        v === PreviewQuality.HIGH || v === PreviewQuality.ORIGINAL) {
        this.previewQuality = v;
      }
    });
    AppSettings.getBool(ctx, AppSettings.KEY_LOG_ENABLED, true).then((v: boolean): void => {
      Logger.setEnabled(v);
    });
  }

  /** 设置大图预览质量档位：即时生效并持久化 */
  async setPreviewQuality(q: number): Promise<void> {
    if (q !== PreviewQuality.LOW && q !== PreviewQuality.MEDIUM &&
      q !== PreviewQuality.HIGH && q !== PreviewQuality.ORIGINAL) {
      return;
    }
    this.previewQuality = q;
    const ctx = this.context;
    if (ctx !== undefined) {
      await AppSettings.putNumber(ctx, AppSettings.KEY_PREVIEW_QUALITY, q);
    }
  }

  /** 连接相机：不传 target 时按候选地址逐一建立（连接即探测，不再单独开探测连接） */
  async connect(target?: CameraTarget): Promise<void> {
    if (this.state === ConnState.Probing || this.state === ConnState.Handshaking ||
      this.state === ConnState.Reconnecting || this.state === ConnState.Ready ||
      this.state === ConnState.LiveViewActive) {
      return;
    }
    this.intentionalClose = false;
    this.setState(ConnState.Probing, '');
    try {
      // 连接即探测：相机 PTP/IP 为单连接服务，探测连接断开后立即重连会被拒绝，
      // 故直接对候选逐一建立完整链路，TCP 连通性即探测结果（docs/03 记录 #2）
      const list: Array<CameraTarget> = target !== undefined ?
        [target] : await this.buildTargetList();
      let lastErr: string = '';
      for (const t of list) {
        if (this.intentionalClose) {
          return;
        }
        try {
          await this.establish(t.host, t.port);
          return;
        } catch (e) {
          lastErr = Logger.errText(e);
          Logger.warn(TAG, '候选 ' + t.host + ':' + t.port + ' 建立失败: ' + lastErr);
        }
      }
      this.setState(ConnState.WaitingWifi,
        '未找到相机' + (lastErr === '' ? '' : '（' + lastErr + '）') + '，请连接相机 Wi-Fi 后重试');
    } catch (e) {
      this.setState(ConnState.Error, Logger.errText(e));
    }
  }

  /**
   * 连接目标列表：设置页「调试用相机地址」优先（host[:port]，支持相机加入局域网
   * 非网关地址 / 模拟器联调 mock 场景），失败落回自动候选（网关 + 固定兜底）
   */
  private async buildTargetList(): Promise<Array<CameraTarget>> {
    const list: Array<CameraTarget> = [];
    const ctx = this.context;
    if (ctx !== undefined) {
      const addr: string = await AppSettings.getString(ctx, AppSettings.KEY_DEBUG_CAMERA_ADDR, '');
      const manual: CameraTarget | undefined = CameraConnection.parseAddress(addr);
      if (manual !== undefined) {
        Logger.debug(TAG, '使用调试用相机地址: ' + manual.host + ':' + manual.port);
        list.push(manual);
      }
    }
    for (const host of this.buildCandidates()) {
      list.push(new CameraTarget(host, PTP_IP_PORT));
    }
    return list;
  }

  /** 解析 "host" / "host:port"（IPv4）；非法或为空返回 undefined（走自动候选） */
  static parseAddress(addr: string): CameraTarget | undefined {
    const s: string = addr.trim();
    if (s === '') {
      return undefined;
    }
    let host: string = s;
    let port: number = PTP_IP_PORT;
    const idx: number = s.lastIndexOf(':');
    if (idx > 0 && s.indexOf(':') === idx) {
      host = s.substring(0, idx);
      const p: number = parseInt(s.substring(idx + 1), 10);
      if (!isNaN(p) && p > 0 && p < 65536) {
        port = p;
      } else {
        return undefined;
      }
    }
    const parts: Array<string> = host.split('.');
    if (parts.length !== 4) {
      return undefined;
    }
    for (const part of parts) {
      const n: number = parseInt(part, 10);
      if (isNaN(n) || n < 0 || n > 255 || part.length === 0 || part.length > 3) {
        return undefined;
      }
    }
    return new CameraTarget(host, port);
  }

  /** 主动断开（不触发重连） */
  async disconnect(): Promise<void> {
    if (this.state === ConnState.Idle) {
      return;
    }
    this.intentionalClose = true;
    const client = this.client;
    if (client !== undefined) {
      try {
        await client.closeSession();
      } catch (e) {
        // 会话关闭失败继续断开（连接可能已死）
      }
    }
    await this.cleanupLink();
    this.intentionalClose = false;
    this.lastHost = '';
    this.setState(ConnState.Idle, '');
  }

  getClient(): CameraClient | undefined {
    return this.client;
  }

  /**
   * 拍摄：按取景状态排序阶梯——实时取景中 0x90C0 SDRAM（最快最稳）优先，
   * 非取景态 0x9207 写卡优先，另一项次之，标准 0x100E 兜底；
   * 各级响应非 OK 时落下一级并记录日志，全部失败抛聚合错误
   * （回显由 ObjectAdded / 0xC101 事件驱动）
   */
  async capture(): Promise<PtpResult> {
    const client = this.requireClient();
    const errors: Array<string> = [];
    const inLv: boolean = this.state === ConnState.LiveViewActive;
    const r1: PtpResult | undefined =
      await this.tryCaptureTier(inLv ? '0x90C0' : '0x9207', client, errors);
    if (r1 !== undefined) {
      return r1;
    }
    const r2: PtpResult | undefined =
      await this.tryCaptureTier(inLv ? '0x9207' : '0x90C0', client, errors);
    if (r2 !== undefined) {
      return r2;
    }
    const r3: PtpResult | undefined = await this.tryCaptureTier('0x100E', client, errors);
    if (r3 !== undefined) {
      return r3;
    }
    throw new Error(errors.join('；'));
  }

  /** 拍摄阶梯单级：能力门控 + 尝试日志；失败记入 errors 返回 undefined 由调用方落下一级 */
  private async tryCaptureTier(opName: string, client: CameraClient,
    errors: Array<string>): Promise<PtpResult | undefined> {
    try {
      if (opName === '0x9207') {
        if (!client.hasOp(NikonOps.CAPTURE_REC_IN_MEDIA)) {
          return undefined;
        }
        Logger.info(TAG, '拍摄尝试 0x9207 写卡');
        return await client.captureRecInMedia();
      }
      if (opName === '0x90C0') {
        if (!client.hasOp(NikonOps.CAPTURE_REC_IN_SDRAM)) {
          return undefined;
        }
        Logger.info(TAG, '拍摄尝试 0x90C0 SDRAM');
        return await client.captureInSdram();
      }
      Logger.info(TAG, '拍摄尝试 0x100E 标准');
      return await client.capture();
    } catch (e) {
      const msg: string = opName + ' ' + Logger.errText(e);
      errors.push(msg);
      Logger.warn(TAG, '拍摄失败落下一级: ' + msg);
      return undefined;
    }
  }

  /** 点按对焦 */
  async afDrive(): Promise<PtpResult> {
    const client = this.requireClient();
    return client.afDrive();
  }

  async startLiveView(): Promise<void> {
    const engine = this.liveView;
    if (engine === undefined) {
      throw new Error('相机未连接');
    }
    await engine.start();
    this.setState(ConnState.LiveViewActive, '');
  }

  async stopLiveView(): Promise<void> {
    const engine = this.liveView;
    if (engine === undefined) {
      return;
    }
    await engine.stop();
    if (this.state === ConnState.LiveViewActive) {
      this.setState(ConnState.Ready, '');
    }
  }

  /** 刷新电量与存储（连接成功后、属性变化/拍摄完成事件时自动调用） */
  refreshStatus(): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    this.refreshTask(client).catch((e: Error): void => {
      Logger.debug(TAG, '刷新状态失败: ' + e.message);
    });
  }

  /** 页面注册相机事件监听（ObjectAdded / CaptureComplete 等） */
  registerCameraEventListener(listener: (ev: PtpEvent) => void): void {
    this.cameraEventListener = listener;
  }

  unregisterCameraEventListener(listener: (ev: PtpEvent) => void): void {
    if (this.cameraEventListener === listener) {
      this.cameraEventListener = undefined;
    }
  }

  // ---- 内部实现 ----

  private requireClient(): CameraClient {
    const client = this.client;
    if (client === undefined) {
      throw new Error('相机未连接');
    }
    return client;
  }

  private readonly onPtpEvent = (ev: PtpEvent): void => {
    if (ev.eventCode === PtpEventCode.DEVICE_PROP_CHANGED || ev.eventCode === PtpEventCode.CAPTURE_COMPLETE) {
      this.refreshStatus();
    }
    const listener = this.cameraEventListener;
    if (listener !== undefined) {
      try {
        listener(ev);
      } catch (e) {
        Logger.warn(TAG, '相机事件监听器异常');
      }
    }
  };

  private readonly onSessionClosed = (): void => {
    if (this.intentionalClose) {
      return;
    }
    // 仅"已就绪/取景中"的意外断开才自动重连；
    // 建立阶段（Probing/Handshaking/重连尝试中）断开由 establish 调用方自行处理，
    // 否则会与候选循环并发争抢状态机（docs/03 §7 记录 #3）
    if (this.state !== ConnState.Ready && this.state !== ConnState.LiveViewActive) {
      Logger.debug(TAG, '连接关闭（状态 ' + this.state + '，不触发自动重连）');
      return;
    }
    Logger.warn(TAG, '连接意外断开，开始重连');
    // 断线前处于取景：记录以便重连成功后自动恢复；
    // 同时停掉旧取景引擎定时器（新连接会新建引擎，旧引擎否则会以失败帧空转泄漏）
    this.resumeLiveViewAfterReconnect = this.state === ConnState.LiveViewActive;
    const engine = this.liveView;
    if (engine !== undefined && engine.running) {
      engine.stop().catch((e: Error): void => {
        Logger.debug(TAG, '断线停流忽略: ' + e.message);
      });
    }
    this.reconnectFlow().catch((e: Error): void => {
      Logger.error(TAG, '重连流程异常: ' + e.message);
    });
  };

  /** TCP 连接 → PTP/IP 握手 → 事件通道 → GetDeviceInfo → OpenSession → Ready */
  private async establish(host: string, port: number): Promise<void> {
    this.setState(ConnState.Handshaking, '');
    const transport = new WifiTransport();
    const session = new PtpSession(transport);
    session.registerClosedListener(this.onSessionClosed);
    try {
      Logger.info(TAG, 'TCP 连接 ' + host + ':' + port);
      await transport.connect(new CameraTarget(host, port));
      const guid = await this.loadOrCreateGuid();
      const ack: InitCommandAckData = await session.handshake(guid, FRIENDLY_NAME);
      Logger.info(TAG, 'PTP/IP 握手成功: ' + ack.deviceName + '（连接号 ' + ack.connectionNumber + '）');
      // 上次成功地址仅在握手成功后记录，避免失败候选污染重连目标（docs/03 §7 记录 #3）
      this.lastHost = host;
      this.lastPort = port;
      // 竞品真机全天统计：InitCommandAck → 事件通道需稳定等待（成功全部为 ≥650ms 轮次，
      // 0ms 立即建链会被相机在 6~12ms 内复位）
      await CameraConnection.delay(EVENT_SETTLE_MS);
      await session.initEventChannel(ack.connectionNumber);
      Logger.info(TAG, '事件通道已建立');
      // 竞品真机实证：InitEventAck 后立即在事件通道发 PING；缺少这一步相机会
      // 在 ~4s 后断开连接并严拒后续连接（PONG 不强制，发出即满足相机侧预期）
      await session.sendEventKeepalive();
      Logger.debug(TAG, '事件通道 PING 已发送');
      const client = new CameraClient(session);
      const info: DeviceInfoParsed = await client.getDeviceInfo();
      Logger.info(TAG, 'GetDeviceInfo: ' + info.manufacturer + ' ' + info.model + ' V' + info.deviceVersion);
      // Wi-Fi 模式广播的操作码列表与 USB 可能不同（hasOp 门控依据），连接时打一次
      let opsText = '';
      for (const op of info.operationsSupported) {
        opsText += (opsText === '' ? '' : ',') + '0x' + op.toString(16);
      }
      Logger.info(TAG, '支持操作码(' + info.operationsSupported.length + '): ' + opsText);
      // DevicePropsSupported dump：ISO(0x500F) 等属性 Wi-Fi 支持面标定用（BUG3：Auto ISO 真机仅报基础值）
      let propsText = '';
      for (const prop of info.propsSupported) {
        propsText += (propsText === '' ? '' : ',') + '0x' + prop.toString(16);
      }
      Logger.info(TAG, '支持属性码(' + info.propsSupported.length + '): ' + propsText);
      await client.openSession(1);
      session.registerEventListener(this.onPtpEvent);
      this.transport = transport;
      this.session = session;
      this.client = client;
      this.cameraInfo.manufacturer = info.manufacturer;
      this.cameraInfo.model = info.model;
      this.cameraInfo.deviceVersion = info.deviceVersion;
      this.cameraInfo.serialNumber = info.serialNumber;
      this.cameraInfo.operationsSupported = info.operationsSupported;
      this.cameraInfo.propsSupported = info.propsSupported;
      this.gallery = new ObjectStore(client);
      this.liveView = new LiveViewEngine(client);
      this.liveView.setFps(this.prefFps);
      this.setState(ConnState.Ready, '');
      this.startKeepalive();
      this.refreshStatus();
      // 意外断线前处于取景：重连后自动恢复取景（失败保持 Ready，不影响连接本身）
      if (this.resumeLiveViewAfterReconnect) {
        this.resumeLiveViewAfterReconnect = false;
        this.startLiveView().catch((e: Error): void => {
          Logger.warn(TAG, '重连后恢复取景失败: ' + e.message);
        });
      }
    } catch (e) {
      const wasIntentional = this.intentionalClose;
      this.intentionalClose = true;
      try {
        await transport.disconnect();
      } catch (closeErr) {
        Logger.debug(TAG, '建立失败后关闭传输忽略');
      }
      this.intentionalClose = wasIntentional;
      throw new Error('连接相机失败: ' + Logger.errText(e));
    }
  }

  /**
   * 断线自动重连：3 次退避（1s/2s/3s）；每次先试上次成功地址，
   * 再重新发现候选（相机 AP 网段可能变化，docs/03 §7 记录 #3），耗尽转 Error
   */
  private async reconnectFlow(): Promise<void> {
    if (this.reconnecting) {
      return;
    }
    this.reconnecting = true;
    try {
      this.setState(ConnState.Reconnecting, '连接断开，正在重连');
      await this.cleanupLink();
      for (let attempt = 1; attempt <= RECONNECT_MAX_RETRY; attempt++) {
        await CameraConnection.delay(attempt * RECONNECT_BACKOFF_BASE_MS);
        if (this.intentionalClose) {
          return;
        }
        const hosts: Array<string> = this.buildReconnectHosts();
        for (const host of hosts) {
          if (this.intentionalClose) {
            return;
          }
          try {
            await this.establish(host, this.lastPort);
            return;
          } catch (e) {
            Logger.warn(TAG, '重连候选 ' + host + ':' + this.lastPort + ' 失败: ' + Logger.errText(e));
          }
        }
        if (attempt < RECONNECT_MAX_RETRY) {
          this.setState(ConnState.Reconnecting, '重连中 ' + attempt + '/' + RECONNECT_MAX_RETRY);
        }
      }
      this.setState(ConnState.Error, '重连失败，请检查相机与 Wi-Fi 连接');
    } finally {
      this.reconnecting = false;
    }
  }

  /** 重连候选：上次成功地址优先，其余按现场重新发现（去重） */
  private buildReconnectHosts(): Array<string> {
    const hosts: Array<string> = [];
    if (this.lastHost !== '') {
      hosts.push(this.lastHost);
    }
    const discovered: Array<string> = this.buildCandidates();
    for (const h of discovered) {
      if (hosts.indexOf(h) < 0) {
        hosts.push(h);
      }
    }
    return hosts;
  }

  /** 释放当前链路（停取景、清影库缓存、注销监听、断开传输），不改变对外状态 */
  private async cleanupLink(): Promise<void> {
    this.stopKeepalive();
    const session = this.session;
    const transport = this.transport;
    const gallery = this.gallery;
    const engine = this.liveView;
    this.session = undefined;
    this.client = undefined;
    this.transport = undefined;
    this.liveView = undefined;
    this.gallery = undefined;
    if (engine !== undefined && engine.running) {
      try {
        await engine.stop();
      } catch (e) {
        // 忽略
      }
    }
    if (gallery !== undefined) {
      gallery.clear();
    }
    if (session !== undefined) {
      session.unregisterEventListener(this.onPtpEvent);
      session.unregisterClosedListener(this.onSessionClosed);
    }
    if (transport !== undefined) {
      try {
        await transport.disconnect();
      } catch (e) {
        Logger.debug(TAG, '断开传输忽略');
      }
    }
  }

  /** 启动空闲保活：每 20s 命令通道 PING（事务进行中自动跳过，PONG 静默处理） */
  private startKeepalive(): void {
    this.stopKeepalive();
    this.keepAliveTimer = setInterval((): void => {
      const session = this.session;
      if (session === undefined) {
        return;
      }
      session.sendKeepalive().catch((e: Error): void => {
        Logger.debug(TAG, '保活发送失败: ' + e.message);
      });
    }, KEEPALIVE_INTERVAL_MS);
  }

  private stopKeepalive(): void {
    if (this.keepAliveTimer >= 0) {
      clearInterval(this.keepAliveTimer);
      this.keepAliveTimer = -1;
    }
  }

  private async refreshTask(client: CameraClient): Promise<void> {
    try {
      const battery = await client.getBatteryLevel();
      if (battery >= 0 && battery <= 100) {
        this.cameraInfo.batteryPercent = battery;
      }
    } catch (e) {
      // 电量属性可能不支持，忽略
    }
    try {
      const ids = await client.getStorageIds();
      let total = 0;
      let free = 0;
      for (const id of ids) {
        const si = await client.getStorageInfo(id);
        total += si.maxCapacity;
        free += si.freeSpaceInBytes;
      }
      this.cameraInfo.storageTotal = total;
      this.cameraInfo.storageFree = free;
    } catch (e) {
      // 存储信息可能不可用，忽略
    }
  }

  /** 候选地址：DHCP 网关优先（两种字节序）→ 本机 IP 推导同网段 .1 → 固定 192.168.125.1 兜底（docs/03 记录 #2） */
  private buildCandidates(): Array<string> {
    const list: Array<string> = [];
    try {
      const ipInfo = wifiManager.getIpInfo();
      // IpInfo 数值的字节序存在机型差异，两种解释各入候选一次（仅私有网段放行）
      CameraConnection.pushIfPrivate(list, CameraConnection.toDottedBe(ipInfo.gateway));
      CameraConnection.pushIfPrivate(list, CameraConnection.toDottedLe(ipInfo.gateway));
      CameraConnection.pushGatewayCandidate(list, CameraConnection.toDottedBe(ipInfo.ipAddress));
      CameraConnection.pushGatewayCandidate(list, CameraConnection.toDottedLe(ipInfo.ipAddress));
    } catch (e) {
      Logger.debug(TAG, '读取 Wi-Fi 信息失败，仅使用固定候选地址');
    }
    if (list.indexOf('192.168.125.1') < 0) {
      list.push('192.168.125.1');
    }
    return list;
  }

  /** 私有网段地址直接入候选（去重） */
  private static pushIfPrivate(list: Array<string>, ip: string): void {
    if (!CameraConnection.isPrivateIpv4(ip)) {
      return;
    }
    if (list.indexOf(ip) < 0) {
      list.push(ip);
    }
  }

  private static toDottedBe(v: number): string {
    const u = v >>> 0;
    return ((u >>> 24) & 0xFF) + '.' + ((u >>> 16) & 0xFF) + '.' + ((u >>> 8) & 0xFF) + '.' + (u & 0xFF);
  }

  private static toDottedLe(v: number): string {
    const u = v >>> 0;
    return (u & 0xFF) + '.' + ((u >>> 8) & 0xFF) + '.' + ((u >>> 16) & 0xFF) + '.' + ((u >>> 24) & 0xFF);
  }

  /** 本机 IP 属于私有网段时，推导同网段 .1 网关加入候选 */
  private static pushGatewayCandidate(list: Array<string>, ip: string): void {
    if (!CameraConnection.isPrivateIpv4(ip)) {
      return;
    }
    const parts = ip.split('.');
    const gateway = parts[0] + '.' + parts[1] + '.' + parts[2] + '.1';
    if (list.indexOf(gateway) < 0) {
      list.push(gateway);
    }
  }

  /** 是否私有 IPv4 网段（10.x / 172.16-31.x / 192.168.x） */
  private static isPrivateIpv4(ip: string): boolean {
    const parts = ip.split('.');
    if (parts.length !== 4) {
      return false;
    }
    const a = parseInt(parts[0], 10);
    const b = parseInt(parts[1], 10);
    return (a === 10) || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
  }

  /** GUID：首次随机生成并持久化，之后复用（相机按 GUID 识别设备） */
  private async loadOrCreateGuid(): Promise<Uint8Array> {
    const ctx = this.context;
    if (ctx === undefined) {
      return GuidUtil.randomGuid();
    }
    try {
      const prefs = await preferences.getPreferences(ctx, PREF_NAME);
      // SDK 26 已移除 getString 等类型化方法，改用通用 get + typeof 收窄
      const saved = await prefs.get(PREF_KEY_GUID, '');
      if (typeof saved === 'string' && saved.length === 32) {
        return GuidUtil.fromHexString(saved);
      }
      const guid = await GuidUtil.randomGuid();
      await prefs.put(PREF_KEY_GUID, GuidUtil.toHexString(guid));
      await prefs.flush();
      return guid;
    } catch (e) {
      Logger.warn(TAG, 'GUID 持久化失败，使用随机值');
      return GuidUtil.randomGuid();
    }
  }

  private setState(state: ConnState, reason: string): void {
    this.state = state;
    this.stateReason = reason;
    Logger.info(TAG, '状态 → ' + state + (reason === '' ? '' : '（' + reason + '）'));
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}
