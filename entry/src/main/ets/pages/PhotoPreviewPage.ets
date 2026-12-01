import { display } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { DownloadTask } from '../core/camera/DownloadTask';
import { ObjectStore } from '../core/camera/ObjectStore';
import { PhotoSaveOutcome, PhotoSaver } from '../core/util/PhotoSaver';
import { Logger } from '../core/util/Logger';
import { DownloadState, ObjectItem, PreviewQuality } from '../model/CameraTypes';

const TAG: string = 'PhotoPreviewPage';
const TOAST_DURATION_MS: number = 2000;
/** 预览 LRU 容量（前/当前/后） */
const PREVIEW_LRU_CAPACITY: number = 3;
/** 「中」档解码长边上限（px） */
const MEDIUM_DECODE_EDGE: number = 1440;
/** 双击缩放倍数 */
const DOUBLE_TAP_ZOOM: number = 2.5;
/** 双指捏合缩放上限 */
const PINCH_MAX: number = 5;

/** 文件大小展示 */
function fmtSize(bytes: number): string {
  if (bytes >= 1024 * 1024) {
    return (bytes / 1024 / 1024).toFixed(1) + ' MB';
  }
  if (bytes >= 1024) {
    return (bytes / 1024).toFixed(0) + ' KB';
  }
  return bytes + ' B';
}

/** 预览 LRU 条目（pm 归预览页所有；LOW 档缩略图归网格 LRU，不入本表） */
class PreviewEntry {
  pm: image.PixelMap;
  isOriginal: boolean;
  width: number;
  height: number;

  constructor(pm: image.PixelMap, isOriginal: boolean, width: number, height: number) {
    this.pm = pm;
    this.isOriginal = isOriginal;
    this.width = width;
    this.height = height;
  }
}

/** 当前预览图 intrinsic 尺寸（px，平移钳位用） */
class PreviewSizeMeta {
  width: number = 0;
  height: number = 0;
}

/** LazyForEach 数据源（影库条目只读快照） */
class PreviewDataSource implements IDataSource {
  private items: Array<ObjectItem> = [];
  private listeners: Array<DataChangeListener> = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): ObjectItem {
    if (index < 0 || index >= this.items.length) {
      return new ObjectItem(0, 0, '', 0, 0, '');
    }
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const i: number = this.listeners.indexOf(listener);
    if (i >= 0) {
      this.listeners.splice(i, 1);
    }
  }

  reload(items: Array<ObjectItem>): void {
    this.items = items;
    for (const l of this.listeners) {
      l.onDataReloaded();
    }
  }
}

@Builder
export function photoPreviewBuilder() {
  PhotoPreviewPage()
}

/**
 * 相册式全屏预览页（docs/02 §7）：
 * - Swiper + LazyForEach 左右滑动切页；双击 1x↔2.5x；双指捏合 1–5x；放大后单指平移（钳位）
 * - 渐进加载：缩略图秒显 → 按质量档位解码替换；相邻页串行预取；LRU 容量 3
 * - 底部「查看原图」按钮（当前页升级为全分辨率解码）+ 右下角 ↓ 单张保存（经系统确认弹窗）
 * - RAW(.NEF)/视频(.MOV/.MP4) 占位卡：不下载、隐藏底部操作条
 * - 独立压栈 NavDestination：全面屏返回手势天然仅关闭预览页（影库保留）
 */
@ComponentV2
export struct PhotoPreviewPage {
  conn: CameraConnection = CameraConnection.getInstance();
  navPathStack: NavPathStack = new NavPathStack();
  dataSource: PreviewDataSource = new PreviewDataSource();
  @Provider('pvIndex') pvIndex: number = 0;
  @Provider('pvPm') pvPm: image.PixelMap | undefined = undefined;
  @Provider('pvMeta') pvMeta: PreviewSizeMeta = new PreviewSizeMeta();
  @Provider('pvPhase') pvPhase: string = 'loading';
  @Provider('pvError') pvError: string = '';
  @Provider('pvZoomed') pvZoomed: boolean = false;
  @Provider('pvChrome') pvChrome: boolean = true;
  @Local isOriginalLoaded: boolean = false;
  @Local origLoading: boolean = false;
  @Local saveBusy: boolean = false;
  @Local toastMsg: string = '';
  @Local inited: boolean = false;
  @Local total: number = 0;
  private items: Array<ObjectItem> = [];
  private previewLru: Map<number, PreviewEntry> = new Map<number, PreviewEntry>();
  private gen: number = 0;
  private toastTimer: number = -1;

  aboutToDisappear(): void {
    // 递增代数使在途加载全部作废（完成时按代数丢弃并释放）
    this.gen++;
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    for (const entry of this.previewLru.values()) {
      if (entry.pm !== undefined) {
        entry.pm.release();
      }
    }
    this.previewLru.clear();
    // LOW 档 pvPm 为网格 LRU 缩略图（非本页所有），只断引用不释放
    this.pvPm = undefined;
  }

  build() {
    NavDestination() {
      Stack() {
        if (this.inited && this.total > 0) {
          this.swiperBody()
        } else if (this.inited) {
          Column({ space: 12 }) {
            Text('相机未连接或影库为空')
              .fontSize(14)
              .fontColor('#999999')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
        if (this.inited && this.pvChrome) {
          this.topBar()
          this.bottomBar()
        }
        if (this.toastMsg !== '') {
          Text(this.toastMsg)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor('#CC000000')
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .borderRadius(16)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '80%' })
            .align(Alignment.Bottom)
            .margin({ bottom: 140 })
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .backgroundColor('#000000')
    .onReady((ctx: NavDestinationContext) => {
      this.initFromContext(ctx);
    })
  }

  /** 顶栏：关闭 + 文件名 + 页码计数 */
  @Builder
  topBar() {
    Row({ space: 10 }) {
      Text('关闭')
        .fontSize(15)
        .fontColor('#FFFFFF')
        .padding({ left: 4, right: 4, top: 4, bottom: 4 })
        .onClick(() => {
          this.navPathStack.pop();
        })
      Text(this.currentName())
        .fontSize(13)
        .fontColor('#CCCCCC')
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text((this.pvIndex + 1) + ' / ' + this.total)
        .fontSize(13)
        .fontColor('#CCCCCC')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor('#66000000')
    .align(Alignment.Top)
  }

  /**
   * 底部操作条：居中「查看原图」（黑色半透明胶囊，仅 JPEG）+ 右下角 ↓ 单张保存
   * （JPEG/RAW 均可，复制原文件到保存目录；视频暂不支持）。条本体不拦截图像区手势。
   */
  @Builder
  bottomBar() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.showOrigButton()) {
        Text('查看原图')
          .fontSize(14)
          .fontColor('#FFFFFF')
          .backgroundColor('#99000000')
          .borderRadius(20)
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .margin({ bottom: 28 })
          .opacity(this.origLoading ? 0.5 : 1)
          .enabled(!this.origLoading)
          .onClick(() => {
            this.onOrigTap();
          })
      }
      if (this.showSaveButton()) {
        Stack() {
          if (this.saveBusy) {
            LoadingProgress()
              .width(22)
              .height(22)
              .color('#FFFFFF')
          } else {
            SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
              .fontSize(22)
              .fontColor(['#FFFFFF'])
          }
        }
        .width(46)
        .height(46)
        .backgroundColor('#99000000')
        .borderRadius(23)
        .align(Alignment.End)
        .margin({ right: 16, bottom: 28 })
        .onClick(() => {
          this.onSaveTap();
        })
      }
    }
    .width('100%')
    .height(96)
    .align(Alignment.Bottom)
  }

  /** Swiper 主体（放大时禁滑动，平移交给接手层） */
  @Builder
  swiperBody() {
    Swiper() {
      LazyForEach(this.dataSource, (item: ObjectItem, index: number) => {
        PreviewItemView({ item: item, cellIndex: index, onRetry: (): void => {
          this.loadCurrent(false);
        } })
      }, (item: ObjectItem) => item.handle.toString())
    }
    .index(this.pvIndex)
    .loop(false)
    .indicator(false)
    .disableSwipe(this.pvZoomed)
    .onChange((i: number) => {
      this.pvIndex = i;
      this.origLoading = false;
      this.loadCurrent(false);
    })
    .width('100%')
    .height('100%')
  }

  // ---- 初始化 ----

  private initFromContext(ctx: NavDestinationContext): void {
    this.navPathStack = ctx.pathStack;
    const gallery = this.conn.gallery;
    this.items = gallery !== undefined ? gallery.items : [];
    this.dataSource.reload(this.items);
    this.total = this.items.length;
    let idx = 0;
    // SDK 将 param 声明为 unknown：不落局部变量，直接 typeof 收窄属性访问
    if (typeof ctx.pathInfo.param === 'number') {
      const startHandle: number = ctx.pathInfo.param;
      for (let i = 0; i < this.items.length; i++) {
        if (this.items[i].handle === startHandle) {
          idx = i;
          break;
        }
      }
    }
    this.pvIndex = idx;
    this.inited = true;
    this.loadCurrent(false);
  }

  // ---- 当前页加载（generation 计数防竞态） ----

  private currentItem(): ObjectItem | undefined {
    if (this.pvIndex < 0 || this.pvIndex >= this.items.length) {
      return undefined;
    }
    return this.items[this.pvIndex];
  }

  private currentName(): string {
    const item = this.currentItem();
    return item !== undefined ? item.name : '';
  }

  private loadCurrent(forceOriginal: boolean): void {
    const item = this.currentItem();
    if (item === undefined) {
      return;
    }
    this.gen++;
    const g: number = this.gen;
    if (forceOriginal) {
      this.origLoading = true;
    } else {
      // 非原图升级路径：先清当前图，让目标页走「缩略图秒显 + Loading」渐进展示
      this.pvPm = undefined;
    }
    this.loadItem(item, g, forceOriginal).catch((e: Error): void => {
      if (g === this.gen) {
        this.pvPhase = 'error';
        this.pvError = e.message;
        this.isOriginalLoaded = false;
      }
      if (forceOriginal) {
        this.origLoading = false;
      }
    });
  }

  private async loadItem(item: ObjectItem, g: number, forceOriginal: boolean): Promise<void> {
    if (!item.isImage) {
      this.pvPhase = 'unsupported';
      this.isOriginalLoaded = false;
      return;
    }
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      this.pvPhase = 'error';
      this.pvError = '相机未连接';
      return;
    }
    const quality: number = this.conn.previewQuality;
    if (!forceOriginal) {
      const hit = this.previewLruGet(item.handle);
      if (hit !== undefined) {
        this.pvPm = hit.pm;
        this.pvMeta.width = hit.width;
        this.pvMeta.height = hit.height;
        this.pvPhase = 'ready';
        this.isOriginalLoaded = hit.isOriginal;
        this.prefetchAround(g);
        return;
      }
    }
    if (quality === PreviewQuality.LOW && !forceOriginal) {
      // 低档：GetThumb 缩略图秒开（网格 LRU 常驻；pm 归网格所有，不入预览 LRU）
      this.pvPhase = 'loading';
      await gallery.loadThumb(item);
      if (g !== this.gen) {
        return;
      }
      const t = item.thumb;
      if (t === undefined) {
        this.pvPhase = 'error';
        this.pvError = '缩略图加载失败';
        return;
      }
      const info = await t.getImageInfo();
      if (g !== this.gen) {
        return;
      }
      this.pvPm = t;
      this.pvMeta.width = info.size.width;
      this.pvMeta.height = info.size.height;
      this.pvPhase = 'ready';
      this.isOriginalLoaded = false;
      this.prefetchAround(g);
      return;
    }
    // 中/高/原图档：下载原图（缓存命中复用）→ 按档位降采样解码
    const maxEdge: number = forceOriginal ? 0 : PhotoPreviewPage.decodeEdgeFor(quality);
    this.pvPhase = 'loading';
    const pm = await gallery.loadPreview(item, getContext(this).cacheDir, maxEdge);
    if (g !== this.gen) {
      if (pm !== undefined) {
        pm.release();
      }
      return;
    }
    const info = await pm.getImageInfo();
    if (g !== this.gen) {
      if (pm !== undefined) {
        pm.release();
      }
      return;
    }
    this.previewLruPut(item.handle, new PreviewEntry(pm, maxEdge === 0, info.size.width, info.size.height));
    this.pvPm = pm;
    this.pvMeta.width = info.size.width;
    this.pvMeta.height = info.size.height;
    this.pvPhase = 'ready';
    this.isOriginalLoaded = maxEdge === 0;
    if (forceOriginal) {
      this.origLoading = false;
    }
    this.prefetchAround(g);
  }

  /** 档位 → 解码长边上限（高=屏幕物理长边；原图=0 不限） */
  private static decodeEdgeFor(quality: number): number {
    if (quality === PreviewQuality.MEDIUM) {
      return MEDIUM_DECODE_EDGE;
    }
    if (quality === PreviewQuality.HIGH) {
      try {
        const d = display.getDefaultDisplaySync();
        return Math.max(d.width, d.height);
      } catch (e) {
        return MEDIUM_DECODE_EDGE;
      }
    }
    return 0;
  }

  // ---- 相邻页串行预取（next → prev；跳过非图片/已缓存） ----

  private prefetchAround(g: number): void {
    this.prefetchOne(this.pvIndex + 1, g).then((): Promise<void> => {
      return this.prefetchOne(this.pvIndex - 1, g);
    }).catch((e: Error): void => {
      Logger.debug(TAG, '预取忽略: ' + e.message);
    });
  }

  private async prefetchOne(idx: number, g: number): Promise<void> {
    if (g !== this.gen) {
      return;
    }
    const gallery = this.conn.gallery;
    if (gallery === undefined || idx < 0 || idx >= this.items.length) {
      return;
    }
    const item = this.items[idx];
    if (!item.isImage || this.previewLru.has(item.handle)) {
      return;
    }
    const quality: number = this.conn.previewQuality;
    try {
      if (quality === PreviewQuality.LOW) {
        await gallery.loadThumb(item);
        return;
      }
      const maxEdge: number = PhotoPreviewPage.decodeEdgeFor(quality);
      const pm = await gallery.loadPreview(item, getContext(this).cacheDir, maxEdge);
      if (g !== this.gen) {
        if (pm !== undefined) {
          pm.release();
        }
        return;
      }
      const info = await pm.getImageInfo();
      if (g !== this.gen) {
        if (pm !== undefined) {
          pm.release();
        }
        return;
      }
      this.previewLruPut(item.handle, new PreviewEntry(pm, maxEdge === 0, info.size.width, info.size.height));
    } catch (e) {
      // 预取失败静默（用户翻到该页时按错误态展示）
    }
  }

  // ---- 预览 LRU（Map 插入序淘汰；正在显示的条目不释放） ----

  private previewLruGet(handle: number): PreviewEntry | undefined {
    const entry = this.previewLru.get(handle);
    if (entry !== undefined) {
      this.previewLru.delete(handle);
      this.previewLru.set(handle, entry);
    }
    return entry;
  }

  private previewLruPut(handle: number, entry: PreviewEntry): void {
    const old = this.previewLru.get(handle);
    if (old !== undefined && old.pm !== undefined && old.pm !== entry.pm) {
      this.previewLru.delete(handle);
      old.pm.release();
    }
    this.previewLru.set(handle, entry);
    while (this.previewLru.size > PREVIEW_LRU_CAPACITY) {
      let oldestKey: number | undefined = undefined;
      for (const key of this.previewLru.keys()) {
        oldestKey = key;
        break;
      }
      if (oldestKey === undefined) {
        break;
      }
      const evicted = this.previewLru.get(oldestKey);
      this.previewLru.delete(oldestKey);
      if (evicted !== undefined && evicted.pm !== undefined) {
        if (evicted.pm === this.pvPm) {
          Logger.debug(TAG, 'LRU 驱逐命中当前显示项，跳过释放');
        } else {
          evicted.pm.release();
        }
      }
    }
  }

  // ---- 「查看原图」/ ↓ 单张保存 ----

  private showOrigButton(): boolean {
    const item = this.currentItem();
    if (item === undefined || !item.isImage) {
      return false;
    }
    if (this.pvPhase !== 'ready' || this.pvPm === undefined) {
      return false;
    }
    return !this.isOriginalLoaded;
  }

  private onOrigTap(): void {
    if (this.origLoading) {
      return;
    }
    this.loadCurrent(true);
  }

  private showSaveButton(): boolean {
    const item = this.currentItem();
    // RAW 无预览但可保存到文件（复制原文件，BUG9）
    return item !== undefined && (item.isImage || item.isRaw);
  }

  private onSaveTap(): void {
    if (this.saveBusy) {
      return;
    }
    const item = this.currentItem();
    const gallery = this.conn.gallery;
    if (item === undefined || (!item.isImage && !item.isRaw)) {
      return;
    }
    if (gallery === undefined) {
      this.showToast('相机未连接');
      return;
    }
    this.saveBusy = true;
    this.saveSingle(item, gallery);
  }

  /** 单张保存（含 RAW）：缓存已有完整原文件直接复用，否则先下载原图，再复制到保存目录 */
  private async saveSingle(item: ObjectItem, gallery: ObjectStore): Promise<void> {
    try {
      const ctx = getContext(this);
      const path: string = ctx.cacheDir + '/' + DownloadTask.safeName(item.name);
      // 缓存完整性校验：半成品/大小不符视为不存在走重下（BUG10）
      if (!DownloadTask.isCacheComplete(ctx.cacheDir, item)) {
        if (item.downloadState === DownloadState.Downloading) {
          this.showToast('该照片正在批量下载中，完成后重试');
          return;
        }
        await gallery.download(item, ctx.cacheDir);
      }
      const outcome: PhotoSaveOutcome = await PhotoSaver.saveToFiles(ctx, [path]);
      if (outcome.savedPaths.length > 0) {
        try {
          fileIo.unlinkSync(path);
        } catch (e) {
          Logger.debug(TAG, '删除已保存临时文件忽略');
        }
        this.showToast('已保存到「' + outcome.savedDirName + '」');
      } else if (outcome.savedDirName === '' && outcome.failedCount === 0) {
        this.showToast('已取消保存');
      } else {
        this.showToast('保存失败，文件保留在应用缓存');
      }
    } catch (e) {
      this.showToast('保存失败: ' + Logger.errText(e));
    } finally {
      this.saveBusy = false;
    }
  }

  // ---- 轻提示 ----

  private showToast(msg: string): void {
    this.toastMsg = msg;
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toastMsg = '';
      this.toastTimer = -1;
    }, TOAST_DURATION_MS);
  }
}

/**
 * 预览页单元格：
 * - 当前页：渐进展示（缩略图秒显→按档位解码替换）+ 缩放/平移/点按手势
 * - 相邻页：缩略图占位（网格 LRU 常驻，翻页滑动过程不闪白）
 * - 手势仲裁：Image 与全屏平移接手层对称挂载同一组手势；未放大时接手层
 *   HitTestMode.None 不参与命中（横向滑动交给 Swiper），放大后接手平移/点按
 */
@ComponentV2
struct PreviewItemView {
  @Param item: ObjectItem = new ObjectItem(0, 0, '', 0, 0, '');
  @Param cellIndex: number = 0;
  @Consumer('pvIndex') pvIndex: number = 0;
  @Consumer('pvPm') pvPm: image.PixelMap | undefined = undefined;
  @Consumer('pvMeta') pvMeta: PreviewSizeMeta = new PreviewSizeMeta();
  @Consumer('pvPhase') pvPhase: string = 'loading';
  @Consumer('pvError') pvError: string = '';
  @Consumer('pvZoomed') pvZoomed: boolean = false;
  @Consumer('pvChrome') pvChrome: boolean = true;
  @Event onRetry: () => void = (): void => {};
  @Local zoomScale: number = 1;
  @Local panOffsetX: number = 0;
  @Local panOffsetY: number = 0;
  @Local centerXPct: string = '50%';
  @Local centerYPct: string = '50%';
  private pinchStartZoom: number = 1;
  private pinchStartPanX: number = 0;
  private pinchStartPanY: number = 0;
  private panStartX: number = 0;
  private panStartY: number = 0;
  private viewW: number = 0;
  private viewH: number = 0;

  /** 页切换：缩放/平移/中心复位 */
  @Monitor('pvIndex')
  onPvIndexChange(): void {
    this.resetZoom();
  }

  build() {
    Stack() {
      if (this.cellIndex !== this.pvIndex) {
        this.adjacentView()
      } else if (this.pvPhase === 'unsupported') {
        this.unsupportedCard()
      } else if (this.pvPhase === 'error') {
        this.errorCard()
      } else if (this.pvPm !== undefined) {
        this.photoView()
      } else {
        this.loadingView()
      }
    }
    .width('100%')
    .height('100%')
  }

  /** 相邻页占位：缩略图（无则暗底） */
  @Builder
  adjacentView() {
    if (this.item.thumb !== undefined) {
      Image(this.item.thumb)
        .objectFit(ImageFit.Contain)
        .width('100%')
        .height('100%')
    } else {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#111111')
    }
  }

  /** 当前页渐进加载态：缩略图秒显 + 角标转圈 */
  @Builder
  loadingView() {
    Column() {
      if (this.item.thumb !== undefined) {
        Image(this.item.thumb)
          .objectFit(ImageFit.Contain)
          .width('100%')
          .layoutWeight(1)
      } else {
        Column()
          .layoutWeight(1)
      }
      LoadingProgress()
        .width(32)
        .height(32)
        .color('#FFFFFF')
        .margin({ top: 12 })
      Text('正在加载…')
        .fontSize(12)
        .fontColor('#999999')
        .margin({ top: 6, bottom: 32 })
    }
    .width('100%')
    .height('100%')
  }

  /** RAW/视频占位卡：不发起解码；RAW 仍可经右下角保存按钮复制原文件 */
  @Builder
  unsupportedCard() {
    Column({ space: 10 }) {
      Text(this.item.name)
        .fontSize(15)
        .fontColor('#CCCCCC')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '80%' })
      Text(fmtSize(this.item.size))
        .fontSize(12)
        .fontColor('#999999')
      Text(this.item.isRaw ? 'NEF(RAW) 不支持预览，可保存后查看' : '视频格式暂不支持预览')
        .fontSize(12)
        .fontColor('#999999')
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  /** 错误态：原因 + 批量下载冲突提示 + 重试 */
  @Builder
  errorCard() {
    Column({ space: 12 }) {
      Text(this.pvError === '' ? '加载失败' : this.pvError)
        .fontSize(13)
        .fontColor('#AAAAAA')
        .textAlign(TextAlign.Center)
        .padding({ left: 16, right: 16 })
      if (this.pvError.indexOf('正在下载') >= 0) {
        Text('正在批量下载中，完成后点击重试')
          .fontSize(12)
          .fontColor('#999999')
      }
      Button('重试')
        .fontSize(13)
        .height(32)
        .backgroundColor('#2E7D32')
        .onClick(() => {
          this.onRetry();
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  /** 当前页照片：Image（手势）+ 放大后平移接手层（对称手势） */
  @Builder
  photoView() {
    Stack() {
      Image(this.pvPm)
        .objectFit(ImageFit.Contain)
        .width('100%')
        .height('100%')
        .scale({
          x: this.zoomScale,
          y: this.zoomScale,
          centerX: this.centerXPct,
          centerY: this.centerYPct
        })
        .translate({ x: this.panOffsetX, y: this.panOffsetY })
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 })
              .onAction((e: GestureEvent): void => {
                this.onDoubleTap();
              }),
            TapGesture({ count: 1 })
              .onAction((e: GestureEvent): void => {
                this.onSingleTap();
              }),
            PinchGesture({ fingers: 2 })
              .onActionStart((e: GestureEvent): void => {
                this.onPinchStart(e);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.onPinchUpdate(e);
              })
              .onActionEnd((e: GestureEvent): void => {
                this.onPinchEnd();
              })
          )
        )
      // 平移接手层：未放大时 HitTestMode.None 不参与命中（横向滑动交给 Swiper），放大后接手
      Column()
        .width('100%')
        .height('100%')
        .hitTestBehavior(this.zoomScale > 1 ? HitTestMode.Default : HitTestMode.None)
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 })
              .onAction((e: GestureEvent): void => {
                this.onDoubleTap();
              }),
            TapGesture({ count: 1 })
              .onAction((e: GestureEvent): void => {
                this.onSingleTap();
              }),
            PinchGesture({ fingers: 2 })
              .onActionStart((e: GestureEvent): void => {
                this.onPinchStart(e);
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.onPinchUpdate(e);
              })
              .onActionEnd((e: GestureEvent): void => {
                this.onPinchEnd();
              }),
            PanGesture({ fingers: 1 })
              .onActionStart((e: GestureEvent): void => {
                this.onPanStart();
              })
              .onActionUpdate((e: GestureEvent): void => {
                this.onPanUpdate(e);
              })
          )
        )
    }
    .width('100%')
    .height('100%')
    .onAreaChange((oldArea: Area, newArea: Area): void => {
      if (typeof newArea.width === 'number') {
        this.viewW = newArea.width;
      }
      if (typeof newArea.height === 'number') {
        this.viewH = newArea.height;
      }
    })
  }

  // ---- 手势处理 ----

  private resetZoom(): void {
    this.zoomScale = 1;
    this.panOffsetX = 0;
    this.panOffsetY = 0;
    this.centerXPct = '50%';
    this.centerYPct = '50%';
    this.pvZoomed = false;
  }

  private onSingleTap(): void {
    this.pvChrome = !this.pvChrome;
  }

  private onDoubleTap(): void {
    if (this.zoomScale > 1) {
      this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseOut }, (): void => {
        this.resetZoom();
      });
    } else {
      this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseOut }, (): void => {
        this.zoomScale = DOUBLE_TAP_ZOOM;
        this.panOffsetX = 0;
        this.panOffsetY = 0;
        this.centerXPct = '50%';
        this.centerYPct = '50%';
        this.pvZoomed = true;
      });
    }
  }

  private onPinchStart(e: GestureEvent): void {
    this.pinchStartZoom = this.zoomScale;
    this.pinchStartPanX = this.panOffsetX;
    this.pinchStartPanY = this.panOffsetY;
    // 捏合中心跟手（vp → 组件内百分比）；字段不可用（-1）时保持组件中心
    if (this.viewW > 0 && this.viewH > 0 && e.pinchCenterX >= 0 && e.pinchCenterY >= 0) {
      this.centerXPct = Math.min(100, Math.max(0, e.pinchCenterX / this.viewW * 100)).toString() + '%';
      this.centerYPct = Math.min(100, Math.max(0, e.pinchCenterY / this.viewH * 100)).toString() + '%';
    }
  }

  private onPinchUpdate(e: GestureEvent): void {
    const target: number = Math.min(PINCH_MAX, Math.max(1, this.pinchStartZoom * e.scale));
    this.zoomScale = target;
    this.pvZoomed = target > 1;
    this.panOffsetX = this.clampPanX(this.pinchStartPanX);
    this.panOffsetY = this.clampPanY(this.pinchStartPanY);
  }

  private onPinchEnd(): void {
    if (this.zoomScale < 1.05) {
      this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, (): void => {
        this.resetZoom();
      });
    }
  }

  private onPanStart(): void {
    this.panStartX = this.panOffsetX;
    this.panStartY = this.panOffsetY;
  }

  private onPanUpdate(e: GestureEvent): void {
    this.panOffsetX = this.clampPanX(this.panStartX + e.offsetX);
    this.panOffsetY = this.clampPanY(this.panStartY + e.offsetY);
  }

  /** 平移钳位：放大后的显示尺寸不出视口（contain 基准 + 缩放倍数） */
  private clampPanX(x: number): number {
    if (this.pvMeta.width <= 0 || this.pvMeta.height <= 0 || this.viewW <= 0 || this.viewH <= 0) {
      return 0;
    }
    const containScale = Math.min(this.viewW / this.pvMeta.width, this.viewH / this.pvMeta.height);
    const dispW = this.pvMeta.width * containScale * this.zoomScale;
    const maxX = Math.max(0, (dispW - this.viewW) / 2);
    return Math.min(maxX, Math.max(-maxX, x));
  }

  private clampPanY(y: number): number {
    if (this.pvMeta.width <= 0 || this.pvMeta.height <= 0 || this.viewW <= 0 || this.viewH <= 0) {
      return 0;
    }
    const containScale = Math.min(this.viewW / this.pvMeta.width, this.viewH / this.pvMeta.height);
    const dispH = this.pvMeta.height * containScale * this.zoomScale;
    const maxY = Math.max(0, (dispH - this.viewH) / 2);
    return Math.min(maxY, Math.max(-maxY, y));
  }
}
