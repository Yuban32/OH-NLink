import { CameraConnection } from '../core/camera/CameraConnection';
import { ConnState } from '../model/CameraTypes';
import { WizardTab } from './ConnectWizardPage';
import { ShootTab } from './RemoteControlPage';

/**
 * 应用主入口（docs/02 第 5 节；Rev.4 仿华为相机重构，去页签）：
 * - Navigation 条件渲染主页：未连接=连接向导，已连接=遥控拍摄（连接成功自动切换）
 * - 影库/设置改为 Navigation 子页（router_map.json 按名压栈）：
 *   拍摄页控制行左缩略图=影库、右齿轮=设置；向导页右上角齿轮=设置（离线保底）
 * - 拍摄页单一 Column 布局，横竖屏随窗口 auto_rotation 重排（module.json5）
 */
@Entry
@ComponentV2
struct Index {
  conn: CameraConnection = CameraConnection.getInstance();

  build() {
    Navigation(this.conn.navStack) {
      if (this.isOnline()) {
        ShootTab()
      } else {
        WizardTab()
      }
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideToolBar(true)
    .width('100%')
    .height('100%')
  }

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }
}
