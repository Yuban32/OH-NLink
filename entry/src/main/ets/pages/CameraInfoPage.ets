import { CameraConnection } from '../core/camera/CameraConnection';
import { ConnState } from '../model/CameraTypes';

/** 字节数格式化（GB/MB/KB） */
function formatBytes(bytes: number): string {
  if (bytes <= 0) {
    return '--';
  }
  const gb = bytes / (1024 * 1024 * 1024);
  if (gb >= 1) {
    return gb.toFixed(1) + ' GB';
  }
  const mb = bytes / (1024 * 1024);
  if (mb >= 1) {
    return mb.toFixed(0) + ' MB';
  }
  return (bytes / 1024).toFixed(0) + ' KB';
}

/**
 * 相机信息页（docs/02 第 5 节路由表 CameraInfo）：
 * 基本信息（GetDeviceInfo）、电池与存储（运行时属性读取）、连接能力概览。
 */
@Builder
export function cameraInfoBuilder() {
  CameraInfoPage()
}

@ComponentV2
struct CameraInfoPage {
  conn: CameraConnection = CameraConnection.getInstance();

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  build() {
    NavDestination() {
      if (this.isOnline()) {
        Scroll() {
          Column({ space: 16 }) {
            this.basicCard()
            this.storageCard()
            this.capabilityCard()
            Button('刷新状态')
              .width('100%')
              .height(44)
              .fontSize(15)
              .backgroundColor('#2E7D32')
              .onClick(() => {
                this.conn.refreshStatus();
              })
          }
          .width('100%')
          .padding(16)
        }
        .width('100%')
        .height('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      } else {
        Column({ space: 12 }) {
          Text('相机未连接')
            .fontSize(15)
            .fontColor('#999999')
          Text('连接相机后可查看型号、序列号、固件与电量信息')
            .fontSize(13)
            .fontColor('#BBBBBB')
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .title('相机信息')
    .onShown(() => {
      this.conn.refreshStatus();
    })
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor('#888888')
        .layoutWeight(1)
      Text(value)
        .fontSize(14)
        .fontColor('#333333')
        .textAlign(TextAlign.End)
        .constraintSize({ maxWidth: '60%' })
    }
    .width('100%')
  }

  @Builder
  basicCard() {
    Column({ space: 10 }) {
      Text('基本信息')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      this.infoRow('厂商', this.conn.cameraInfo.manufacturer)
      this.infoRow('型号', this.conn.cameraInfo.model)
      this.infoRow('固件版本', this.conn.cameraInfo.deviceVersion)
      this.infoRow('序列号', this.conn.cameraInfo.serialNumber)
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  storageCard() {
    Column({ space: 10 }) {
      Text('电池与存储')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      if (this.conn.cameraInfo.batteryPercent >= 0) {
        this.infoRow('电量', this.conn.cameraInfo.batteryPercent + '%')
      } else {
        this.infoRow('电量', '--')
      }
      this.infoRow('存储剩余', formatBytes(this.conn.cameraInfo.storageFree))
      this.infoRow('存储总容量', formatBytes(this.conn.cameraInfo.storageTotal))
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  capabilityCard() {
    Column({ space: 10 }) {
      Text('连接能力')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      this.infoRow('支持操作码', this.conn.cameraInfo.operationsSupported.length + ' 项')
      this.infoRow('支持属性', this.conn.cameraInfo.propsSupported.length + ' 项')
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }
}
