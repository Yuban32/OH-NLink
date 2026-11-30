import { display, mediaquery } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { CameraConnection } from '../core/camera/CameraConnection';
import { AppSettings } from '../core/util/AppSettings';
import { DownloadState, ObjectItem } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';
import { FLOATING_BAR_CLEARANCE } from './ConnStateUi';

const TAG: string = 'GalleryTab';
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
 * 影库页签（docs/02 第 5 节，页签 1）：
 * - 缩略图网格（LazyForEach + IDataSource + 串行取图队列，防并发打满 PTP 通道）
 * - 多选批量下载（串行队列，进度写入条目，失败跳过继续）
 * - 单张大图预览（下载原图到 cacheDir → 解码 → 全屏查看）
 * - 列数随宽度断点 3/4/6，横竖屏旋转时经 mediaquery 监听重算
 */
@ComponentV2
export struct GalleryTab {
  conn: CameraConnection = CameraConnection.getInstance();
  dataSource: GalleryDataSource = new GalleryDataSource();
  @Local loading: boolean = false;
  @Local itemCount: number = 0;
  @Local selectionMode: boolean = false;
  @Local toastMsg: string = '';
  @Local previewItem: ObjectItem | undefined = undefined;
  @Local previewPm: image.PixelMap | undefined = undefined;
  @Local previewBusy: boolean = false;
  @Local previewError: string = '';
  @Local columnsTemplate: string = '1fr 1fr 1fr';
  private toastTimer: number = -1;
  private thumbQueue: Array<ObjectItem> = [];
  private thumbLoading: boolean = false;
  private batchQueue: Array<ObjectItem> = [];
  private batchRunning: boolean = false;
  private skipRawOnBatch: boolean = false;
  private orientationListener: mediaquery.MediaQueryListener =
    mediaquery.matchMediaSync('(orientation: landscape)');

  private readonly onOrientationChange = (result: mediaquery.MediaQueryResult): void => {
    this.columnsTemplate = GalleryTab.buildColumns();
  };

  aboutToAppear(): void {
    this.columnsTemplate = GalleryTab.buildColumns();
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
    const pm = this.previewPm;
    this.previewPm = undefined;
    this.previewItem = undefined;
    if (pm !== undefined) {
      pm.release();
    }
  }

  build() {
    Stack() {
      Column() {
        this.toolbarRow()
        this.gridOrState()
      }
      .width('100%')
      .height('100%')

      // 大图预览遮罩
      if (this.previewItem !== undefined) {
        this.previewOverlay()
      }

      // 轻提示
      if (this.toastMsg !== '') {
        Text(this.toastMsg)
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor('#CC000000')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .borderRadius(16)
          .margin({ bottom: FLOATING_BAR_CLEARANCE })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '80%' })
          .align(Alignment.Bottom)
      }
    }
    .width('100%')
    .height('100%')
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
      .padding({ bottom: FLOATING_BAR_CLEARANCE })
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

  /** 大图预览遮罩 */
  @Builder
  previewOverlay() {
    Column() {
      Row({ space: 8 }) {
        Text(this.previewItem === undefined ? '' : this.previewItem.name)
          .fontSize(13)
          .fontColor('#CCCCCC')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('关闭')
          .fontSize(13)
          .height(32)
          .backgroundColor('#333333')
          .fontColor('#FFFFFF')
          .onClick(() => {
            this.closePreview();
          })
      }
      .width('100%')
      .padding(12)

      if (this.previewPm !== undefined) {
        Image(this.previewPm)
          .objectFit(ImageFit.Contain)
          .layoutWeight(1)
          .width('100%')
      } else if (this.previewBusy) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color('#FFFFFF')
          Text('正在下载原图像…')
            .fontSize(13)
            .fontColor('#AAAAAA')
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.previewError !== '') {
        Column({ space: 12 }) {
          Text(this.previewError)
            .fontSize(13)
            .fontColor('#AAAAAA')
            .textAlign(TextAlign.Center)
            .padding(16)
          Button('重试')
            .fontSize(13)
            .height(32)
            .backgroundColor('#2E7D32')
            .onClick(() => {
              const item = this.previewItem;
              if (item !== undefined) {
                this.openPreview(item);
              }
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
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
      this.openPreview(item);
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
    let queued = 0;
    for (const item of gallery.items) {
      if (!item.selected) {
        continue;
      }
      if (this.skipRawOnBatch && item.isRaw) {
        // RAW+JPEG 双格式时仅下载 JPEG（设置页开关）
        item.selected = false;
        continue;
      }
      if (item.downloadState !== DownloadState.Downloading &&
        item.downloadState !== DownloadState.Completed) {
        this.batchQueue.push(item);
        queued++;
      }
    }
    if (queued > 0) {
      this.showToast('开始下载 ' + queued + ' 项');
      this.pumpBatch();
    }
  }

  private pumpBatch(): void {
    if (this.batchRunning) {
      return;
    }
    const gallery = this.conn.gallery;
    const item = this.batchQueue.shift();
    if (gallery === undefined || item === undefined) {
      return;
    }
    this.batchRunning = true;
    gallery.download(item, getContext(this).cacheDir).then((): void => {
      this.batchRunning = false;
      item.selected = false;
      if (this.batchQueue.length === 0) {
        this.showToast('批量下载完成');
      }
      this.pumpBatch();
    }).catch((e: Error): void => {
      this.batchRunning = false;
      item.selected = false;
      Logger.warn(TAG, '批量下载单项失败: ' + e.message);
      if (this.batchQueue.length === 0) {
        this.showToast('批量下载结束（部分失败）');
      }
      this.pumpBatch();
    });
  }

  // ---- 大图预览 ----

  private openPreview(item: ObjectItem): void {
    if (item.downloadState === DownloadState.Downloading) {
      this.showToast('正在下载中');
      return;
    }
    const old = this.previewPm;
    this.previewPm = undefined;
    if (old !== undefined) {
      old.release();
    }
    this.previewItem = item;
    this.previewError = '';
    this.previewBusy = true;
    this.previewTask(item).catch((e: Error): void => {
      if (this.previewItem === item) {
        this.previewError = e.message;
        this.previewBusy = false;
      }
    });
  }

  private async previewTask(item: ObjectItem): Promise<void> {
    const gallery = this.conn.gallery;
    if (gallery === undefined) {
      this.previewBusy = false;
      return;
    }
    const path: string = await gallery.download(item, getContext(this).cacheDir);
    const source = image.createImageSource('file://' + path);
    const pm = await source.createPixelMap();
    await source.release();
    if (this.previewItem !== item) {
      // 预览已关闭或切换，丢弃本帧
      pm.release();
      return;
    }
    this.previewPm = pm;
    this.previewBusy = false;
  }

  private closePreview(): void {
    const pm = this.previewPm;
    this.previewPm = undefined;
    this.previewItem = undefined;
    this.previewError = '';
    this.previewBusy = false;
    if (pm !== undefined) {
      pm.release();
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
