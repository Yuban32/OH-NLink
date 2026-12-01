import { display, mediaquery } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { DownloadTask } from '../core/camera/DownloadTask';
import { AppSettings } from '../core/util/AppSettings';
import { PhotoSaveOutcome, PhotoSaver } from '../core/util/PhotoSaver';
import { DownloadState, ObjectItem } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';

const TAG: string = 'GalleryPage';
const TOAST_DURATION_MS: number = 2000;

/** LazyForEach 数据源（影库条目只读包装，重载时整体 onDataReloaded） */
class GalleryDataSource implements IDataSource {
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
    const i = this.listeners.indexOf(listener);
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

/**
 * 影库页（docs/02 第 5 节；Rev.4：原页签 1 改 Navigation 子页 Gallery，去页签栏）：
 * - 缩略图网格（LazyForEach + IDataSource + 串行取图队列，防并发打满 PTP 通道）
 * - 多选批量下载（串行队列，进度写入条目，失败跳过继续）→ 完成后经系统确认弹窗批量保存到图库
 * - 点击格子压栈进入相册式全屏预览页（PhotoPreview：手势缩放/滑动切页/查看原图/单张保存）
 * - 列数随宽度断点 3/4/6，横竖屏旋转时经 mediaquery 监听重算
 */
@Builder
export function galleryBuilder() {
  GalleryPage()
}

@ComponentV2
export struct GalleryPage {
  conn: CameraConnection = CameraConnection.getInstance();
  dataSource: GalleryDataSource = new GalleryDataSource();
  navPathStack: NavPathStack = new NavPathStack();
  @Local loading: boolean = false;
  @Local itemCount: number = 0;
  @Local selectionMode: boolean = false;
  @Local toastMsg: string = '';
  @Local columnsTemplate: string = '1fr 1fr 1fr';
  private toastTimer: number = -1;
  private thumbQueue: Array<ObjectItem> = [];
  private thumbLoading: boolean = false;
  private batchQueue: Array<ObjectItem> = [];
  private batchRunning: boolean = false;
  /** 本批已就绪（缓存命中或下载完成）的待保存路径 */
  private batchDonePaths: Array<string> = [];
  private skipRawOnBatch: boolean = false;
  private orientationListener: mediaquery.MediaQueryListener =
    mediaquery.matchMediaSync('(orientation: landscape)');

  private readonly onOrientationChange = (result: mediaquery.MediaQueryResult): void => {
    this.columnsTemplate = GalleryPage.buildColumns();
  };

  aboutToAppear(): void {
    this.columnsTemplate = GalleryPage.buildColumns();
    this.orientationListener.on('change', this.onOrientationChange);
    this.loadSkipRawPref();
    if (this.itemCount === 0) {
      this.loadList();
    }
  }

  aboutToDisappear(): void {
    this.orientationListener.off('change', this.onOrientationChange);
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    this.thumbQueue = [];
    this.batchQueue = [];
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          this.toolbarRow()
          this.gridOrState()
        }
        .width('100%')
        .height('100%')

        // 轻提示
        if (this.toastMsg !== '') {
          Text(this.toastMsg)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor('#CC000000')
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .borderRadius(16)
            .margin({ bottom: 24 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '80%' })
            .align(Alignment.Bottom)
        }
      }
      .width('100%')
      .height('100%')
    }
    .title('影库')
    .onReady((ctx: NavDestinationContext) => {
      Logger.debug(TAG, 'Gallery onReady');
      this.navPathStack = ctx.pathStack;
    })
    // 带结果出栈：触发推入方 onPop 回调（拍摄页据此恢复取景）；直接返回键 pop 无结果不会触发
    .onBackPressed(() => {
      Logger.debug(TAG, 'Gallery onBackPressed');
      // pop(true) 会命中 pop(animated?: boolean) 重载而非 pop(result)，必须传非布尔结果触发 onPop
      this.navPathStack.pop(1);
      return true;
    })
  }

  @Builder
  toolbarRow() {
    Row({ space: 8 }) {
      if (this.selectionMode) {
        Button('全选')
          .fontSize(13)
          .height(32)
          .backgroundColor('#F2F3F5')
          .fontColor('#333333')
          .onClick(() => {
            this.toggleSelectAll();
          })
        Text('已选 ' + this.selectedCount() + ' 项')
          .fontSize(13)
          .fontColor('#666666')
          .layoutWeight(1)
        Button('下载')
          .fontSize(13)
          .height(32)
          .backgroundColor('#2E7D32')
          .enabled(this.selectedCount() > 0)
          .onClick(() => {
            this.startBatchDownload();
          })
        Button('完成')
          .fontSize(13)
          .height(32)
          .backgroundColor('#F2F3F5')
          .fontColor('#333333')
          .onClick(() => {
            this.exitSelectionMode();
          })
      } else {
        Text('共 ' + this.itemCount + ' 项')
          .fontSize(13)
          .fontColor('#666666')
          .layoutWeight(1)
        Button('刷新')
          .fontSize(13)
          .height(32)
          .backgroundColor('#F2F3F5')
          .fontColor('#333333')
          .onClick(() => {
            this.loadList();
          })
        Button('选择')
          .fontSize(13)
          .height(32)
          .backgroundColor('#F2F3F5')
          .fontColor('#333333')
          .onClick(() => {
            this.selectionMode = true;
          })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
  }

  /** 列表 / 加载 / 空态 */
  @Builder
  gridOrState() {
    if (this.conn.gallery === undefined) {
      Column({ space: 12 }) {
        Text('相机未连接')
          .fontSize(15)
          .fontColor('#999999')
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.loading && this.itemCount === 0) {
      Column({ space: 12 }) {
        LoadingProgress()
          .width(36)
          .height(36)
        Text('正在加载影库…')
          .fontSize(13)
          .fontColor('#999999')
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.itemCount === 0) {
      Column({ space: 12 }) {
        Text('相机内暂无影像')
          .fontSize(15)
          .fontColor('#999999')
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Grid() {
        LazyForEach(this.dataSource, (item: ObjectItem) => {
          GridItem() {
            this.cell(item)
          }
        }, (item: ObjectItem) => item.handle.toString())
      }
      .columnsTemplate(this.columnsTemplate)
      .columnsGap(2)
      .rowsGap(2)
      .cachedCount(6)
      .layoutWeight(1)
      .width('100%')
      .padding({ bottom: 24 })
    }
  }

  /** 缩略图单元格：图 / 占位 + 下载进度遮罩 + 选中标记 */
  @Builder
  cell(item: ObjectItem) {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (item.thumb !== undefined) {
        Image(item.thumb)
          .width('100%')
          .aspectRatio(1)
          .objectFit(ImageFit.Cover)
      } else {
        Column()
          .width('100%')
          .aspectRatio(1)
          .backgroundColor('#EDEDED')
          .onAppear(() => {
            this.requestThumb(item);
          })
      }

      if (item.downloadState === DownloadState.Downloading) {
        Column({ space: 4 }) {
          Progress({ value: item.downloadProgress, total: 100, type: ProgressType.Linear })
            .width('70%')
            .color('#2E7D32')
          Text(item.downloadProgress + '%')
            .fontSize(11)
            .fontColor('#FFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#66000000')
      }

      if (item.selected) {
        Stack() {
          Circle({ width: 22, height: 22 })
            .fill('#2E7D32')
          Text('✓')
            .fontSize(13)
            .fontColor('#FFFFFF')
        }
        .margin(6)
      }
    }
    .onClick(() => {
      this.onCellTap(item);
    })
  }

  // ---- 列表加载与选择 ----

  private loadList(): void {
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      this.showToast('相机未连接');
      return;
    }
    if (this.loading) {
      return;
    }
    this.loading = true;
    gallery.loadAll().then((count: number): void => {
      this.dataSource.reload(gallery.items);
      this.itemCount = count;
      this.loading = false;
      if (count === 0) {
        this.showToast('相机内暂无影像');
      }
    }).catch((e: Error): void => {
      this.loading = false;
      this.showToast('加载影库失败: ' + e.message);
    });
  }

  private selectedCount(): number {
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      return 0;
    }
    let n = 0;
    for (const item of gallery.items) {
      if (item.selected) {
        n++;
      }
    }
    return n;
  }

  private toggleSelectAll(): void {
    const gallery = this.conn.gallery;
    if (gallery === undefined || gallery.items.length === 0) {
      return;
    }
    const all = this.selectedCount() === gallery.items.length;
    for (const item of gallery.items) {
      item.selected = !all;
    }
  }

  private exitSelectionMode(): void {
    this.selectionMode = false;
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      return;
    }
    for (const item of gallery.items) {
      item.selected = false;
    }
  }

  private onCellTap(item: ObjectItem): void {
    if (this.selectionMode) {
      item.selected = !item.selected;
    } else {
      // 防连点双推（预览页已在栈上时忽略，对齐拍摄页 openGallery 守卫）
      if (this.navPathStack.size() > 1) {
        return;
      }
      // 压栈进入相册式全屏预览页（独立 NavDestination，返回手势仅关闭预览）
      this.navPathStack.pushPathByName('PhotoPreview', item.handle);
    }
  }

  /** 读取「批量下载跳过 RAW」偏好 */
  private loadSkipRawPref(): void {
    AppSettings.getBool(getContext(this), AppSettings.KEY_SKIP_RAW, false).then((v: boolean): void => {
      this.skipRawOnBatch = v;
    });
  }

  // ---- 串行缩略图队列（防并发打满 PTP 通道） ----

  private requestThumb(item: ObjectItem): void {
    if (item.thumb !== undefined) {
      return;
    }
    if (this.thumbQueue.indexOf(item) >= 0) {
      return;
    }
    this.thumbQueue.push(item);
    this.pumpThumbQueue();
  }

  private pumpThumbQueue(): void {
    if (this.thumbLoading || this.thumbQueue.length === 0) {
      return;
    }
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      this.thumbQueue = [];
      return;
    }
    const item = this.thumbQueue.shift();
    if (item === undefined) {
      return;
    }
    if (item.thumb !== undefined) {
      this.pumpThumbQueue();
      return;
    }
    this.thumbLoading = true;
    gallery.loadThumb(item).then((): void => {
      this.thumbLoading = false;
      this.pumpThumbQueue();
    }).catch((e: Error): void => {
      this.thumbLoading = false;
      Logger.debug(TAG, '缩略图加载失败: ' + e.message);
      this.pumpThumbQueue();
    });
  }

  // ---- 批量下载（串行） ----

  private startBatchDownload(): void {
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      return;
    }
    this.batchDonePaths = [];
    let queued = 0;
    let ready = 0;
    const ctx = getContext(this);
    for (const item of gallery.items) {
      if (!item.selected) {
        continue;
      }
      if (this.skipRawOnBatch && item.isRaw) {
        // RAW+JPEG 双格式时仅下载 JPEG（设置页开关）
        item.selected = false;
        continue;
      }
      if (item.downloadState === DownloadState.Downloading) {
        continue;
      }
      // 缓存已有完整原文件（此前保存取消/预览已下载原图）直接进入待保存，不重传；
      // 半成品/大小不符视为不存在走重下（BUG10）
      const path: string = ctx.cacheDir + '/' + DownloadTask.safeName(item.name);
      const complete: boolean = DownloadTask.isCacheComplete(ctx.cacheDir, item);
      item.selected = false;
      if (complete) {
        this.batchDonePaths.push(path);
        ready++;
        continue;
      }
      this.batchQueue.push(item);
      queued++;
    }
    if (queued > 0) {
      this.showToast('开始下载 ' + queued + ' 项');
      this.pumpBatch();
    } else if (ready > 0) {
      this.finishBatch();
    }
  }

  private pumpBatch(): void {
    if (this.batchRunning) {
      return;
    }
    const gallery = this.conn.gallery;
    const item = this.batchQueue.shift();
    if (gallery === undefined) {
      this.batchQueue = [];
      return;
    }
    if (item === undefined) {
      this.finishBatch();
      return;
    }
    this.batchRunning = true;
    gallery.download(item, getContext(this).cacheDir).then((path: string): void => {
      this.batchRunning = false;
      this.batchDonePaths.push(path);
      this.pumpBatch();
    }).catch((e: Error): void => {
      this.batchRunning = false;
      Logger.warn(TAG, '批量下载单项失败: ' + e.message);
      this.pumpBatch();
    });
  }

  /** 本批队列耗尽：收集到的就绪路径经系统确认弹窗批量保存到图库 */
  private finishBatch(): void {
    if (this.batchDonePaths.length === 0) {
      this.showToast('批量下载结束（部分失败）');
      return;
    }
    const paths: Array<string> = this.batchDonePaths;
    this.batchDonePaths = [];
    this.saveBatchToGallery(paths);
  }

  private async saveBatchToGallery(paths: Array<string>): Promise<void> {
    try {
      const outcome: PhotoSaveOutcome = await PhotoSaver.saveToGallery(getContext(this), paths);
      if (outcome.savedPaths.length > 0) {
        // 已保存的临时文件清理；拒收项与被拒批次保留缓存
        for (const p of outcome.savedPaths) {
          try {
            fileIo.unlinkSync(p);
          } catch (e) {
            Logger.debug(TAG, '删除已保存临时文件忽略');
          }
        }
        if (outcome.failedCount > 0) {
          this.showToast('已保存 ' + outcome.savedPaths.length + ' 项，' + outcome.failedCount +
            ' 项格式图库不支持（保留在应用缓存）');
        } else {
          this.showToast('已保存到系统图库 ' + outcome.savedPaths.length + ' 项');
        }
      } else if (outcome.userDenied) {
        this.showToast('已取消保存，文件保留在应用缓存');
      } else {
        this.showToast('保存失败：格式图库暂不支持（文件保留在应用缓存）');
      }
    } catch (e) {
      this.showToast('保存到图库失败: ' + Logger.errText(e));
    }
  }

  // ---- 断点列数（3 / 4 / 6，横竖屏旋转经 mediaquery 触发重算） ----

  private static buildColumns(): string {
    let widthVp = 360;
    try {
      const d = display.getDefaultDisplaySync();
      const density = d.densityPixels > 0 ? d.densityPixels : 3;
      widthVp = d.width / density;
    } catch (e) {
      widthVp = 360;
    }
    const cols = widthVp >= 840 ? 6 : (widthVp >= 600 ? 4 : 3);
    let s = '';
    for (let i = 0; i < cols; i++) {
      s += '1fr ';
    }
    return s.trim();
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
