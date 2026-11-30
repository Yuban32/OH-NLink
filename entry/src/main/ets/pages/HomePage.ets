import { CameraConnection } from '../core/camera/CameraConnection';
import { ConnState } from '../model/CameraTypes';

function connStateLabel(state: ConnState): string {
  switch (state) {
    case ConnState.Idle:
      return '未连接';
    case ConnState.WaitingWifi:
      return '未找到相机';
    case ConnState.Probing:
      return '探测相机中…';
    case ConnState.Handshaking:
      return '正在建立连接…';
    case ConnState.Ready:
      return '已连接';
    case ConnState.LiveViewActive:
      return '实时取景中';
    case ConnState.Reconnecting:
      return '正在重连…';
    case ConnState.Error:
      return '连接异常';
    default:
      return '';
  }
}

function stateColor(state: ConnState): ResourceColor {
  if (state === ConnState.Ready || state === ConnState.LiveViewActive) {
    return '#2E7D32';
  }
  if (state === ConnState.Error) {
    return '#C62828';
  }
  return '#666666';
}

/**
 * 首页（连接中心，docs/02 第 5 节 HomePage）：
 * 连接状态卡、连接/断开操作、断线提示与重试、功能入口（遥控/影库/信息/设置/向导/关于）。
 * 作为 Index 页 Navigation 的主内容（NavBar），非独立路由。
 */
@ComponentV2
export struct HomePageContent {
  conn: CameraConnection = CameraConnection.getInstance();

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  isBusy(): boolean {
    return this.conn.state === ConnState.Probing || this.conn.state === ConnState.Handshaking ||
      this.conn.state === ConnState.Reconnecting;
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        this.statusCard()
        this.actionRow()
        this.entryGrid()
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  statusCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('●')
          .fontSize(12)
          .fontColor(stateColor(this.conn.state))
        Text(connStateLabel(this.conn.state))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
      }
      if (this.conn.stateReason !== '') {
        Text(this.conn.stateReason)
          .fontSize(13)
          .fontColor('#888888')
          .textAlign(TextAlign.Center)
      }
      if (this.isOnline()) {
        if (this.conn.cameraInfo.batteryPercent >= 0) {
          Text(this.conn.cameraInfo.model + ' · 电量 ' + this.conn.cameraInfo.batteryPercent + '%')
            .fontSize(13)
            .fontColor('#888888')
        } else {
          Text(this.conn.cameraInfo.model)
            .fontSize(13)
            .fontColor('#888888')
        }
      }
    }
    .width('100%')
    .padding(20)
    .borderRadius(16)
    .backgroundColor('#F2F3F5')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  actionRow() {
    Row({ space: 12 }) {
      if (this.isBusy()) {
        LoadingProgress()
          .width(24)
          .height(24)
        Text(connStateLabel(this.conn.state))
          .fontSize(14)
          .fontColor('#666666')
      } else {
        if (this.isOnline()) {
          Button('断开连接')
            .backgroundColor('#C62828')
            .fontSize(15)
            .onClick(() => {
              this.conn.disconnect();
            })
        } else {
          Button('连接相机')
            .backgroundColor('#2E7D32')
            .fontSize(15)
            .onClick(() => {
              this.conn.connect();
            })
        }
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  entryGrid() {
    Column({ space: 12 }) {
      Row() {
        Button('遥控拍摄')
          .width('48%')
          .height(48)
          .fontSize(15)
          .enabled(this.isOnline())
          .onClick(() => {
            this.conn.navStack.pushPathByName('RemoteControl', '');
          })
        Button('影库')
          .width('48%')
          .height(48)
          .fontSize(15)
          .enabled(this.isOnline())
          .onClick(() => {
            this.conn.navStack.pushPathByName('Gallery', '');
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)

      Row() {
        Button('相机信息')
          .width('48%')
          .height(48)
          .fontSize(15)
          .enabled(this.isOnline())
          .onClick(() => {
            this.conn.navStack.pushPathByName('CameraInfo', '');
          })
        Button('设置')
          .width('48%')
          .height(48)
          .fontSize(15)
          .onClick(() => {
            this.conn.navStack.pushPathByName('Settings', '');
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)

      Row() {
        Button('连接向导')
          .width('48%')
          .height(48)
          .fontSize(15)
          .onClick(() => {
            this.conn.navStack.pushPathByName('ConnectWizard', '');
          })
        Button('关于')
          .width('48%')
          .height(48)
          .fontSize(15)
          .onClick(() => {
            this.conn.navStack.pushPathByName('About', '');
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width('100%')
  }
}
