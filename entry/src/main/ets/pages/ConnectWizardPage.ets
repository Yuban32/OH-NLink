import { CameraConnection } from '../core/camera/CameraConnection';
import { ConnState } from '../model/CameraTypes';
import { connStateLabel } from './ConnStateUi';

/**
 * 连接向导页（docs/02 第 5 节，未连接态主页；Rev.4 去页签）：
 * 三步图文引导：相机菜单开启 Wi-Fi → 系统设置连接相机热点 → 返回应用自动探测连接。
 * 连接成功后主页由 Index 条件渲染切换为拍摄页，无需本页跳转。
 * 右上角设置齿轮：离线也可进入设置页（配置调试用相机地址等，模拟器联调保底入口）。
 */
@ComponentV2
export struct WizardTab {
  conn: CameraConnection = CameraConnection.getInstance();

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Scroll() {
        Column() {
          Column({ space: 16 }) {
            this.stepItem('1', '在相机上开启 Wi-Fi',
              '尼康 Z 系列相机：菜单 → 设定 →「连接到智能设备」→ Wi-Fi 连接 → 开启。相机屏幕会显示网络名称（SSID）与密码。')
            this.stepItem('2', '手机连接相机热点',
              '打开系统设置 → Wi-Fi，选择相机显示的网络名称并输入密码。若系统提示"无法访问互联网"，请选择仍保持连接。')
            this.stepItem('3', '返回镜桥开始连接',
              '返回本应用，点击下方按钮开始自动探测相机并建立连接。')
            Button('开始连接')
              .width('100%')
              .height(48)
              .fontSize(16)
              .backgroundColor('#2E7D32')
              .onClick(() => {
                this.conn.connect();
              })
            this.statusLine()
            Column({ space: 4 }) {
              Text('连接失败时请检查：')
                .fontSize(12)
                .fontColor('#999999')
              Text('1. 手机未自动切回其他 Wi-Fi；2. 相机进入省电休眠时，先半按快门唤醒；3. 相机菜单中确认 Wi-Fi 仍处于开启状态。')
                .fontSize(12)
                .fontColor('#999999')
                .lineHeight(18)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 4, right: 4 })
          }
          .width('100%')
          .constraintSize({ maxWidth: 560 })
          .padding({ left: 16, right: 16, top: 16, bottom: 24 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      // 右上角设置入口（离线保底：可进设置页配置调试地址/查看关于）
      SymbolGlyph($r('sys.symbol.gearshape'))
        .fontSize(24)
        .fontColor(['#666666'])
        .width(44)
        .height(44)
        .margin({ top: 8, right: 12 })
        .onClick(() => {
          this.conn.navStack.pushPathByName('Settings', '');
        })
    }
    .width('100%')
    .height('100%')
  }

  /** 连接状态轻量行：忙态显示进度与文案，异常显示原因（成功后本页签整体切走） */
  @Builder
  statusLine() {
    if (this.isBusy() || this.conn.stateReason !== '' || this.conn.state === ConnState.Error) {
      Row({ space: 8 }) {
        if (this.isBusy()) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color('#2E7D32')
        }
        Text(connStateLabel(this.conn.state) + (this.conn.stateReason !== '' ? '：' + this.conn.stateReason : ''))
          .fontSize(13)
          .fontColor(this.conn.state === ConnState.Error ? '#C62828' : '#666666')
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  isBusy(): boolean {
    return this.conn.state === ConnState.Probing || this.conn.state === ConnState.Handshaking ||
      this.conn.state === ConnState.Reconnecting;
  }

  @Builder
  stepItem(no: string, title: string, desc: string) {
    Row({ space: 12 }) {
      Stack() {
        Circle({ width: 28, height: 28 })
          .fill('#2E7D32')
        Text(no)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
      }
      .width(28)
      .height(28)

      Column({ space: 4 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#333333')
        Text(desc)
          .fontSize(13)
          .fontColor('#666666')
          .lineHeight(19)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(VerticalAlign.Top)
  }
}
