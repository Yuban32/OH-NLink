import { CameraConnection } from '../core/camera/CameraConnection';
import { HomePageContent } from './HomePage';

/**
 * 应用主页（Navigation 宿主，docs/02 第 5 节）：
 * 主内容为首页连接中心（HomePageContent），子页面经系统路由表 router_map.json
 * 按名压栈（module.json5 已声明 routerMap，无需 .navDestination）。
 */
@Entry
@ComponentV2
struct Index {
  conn: CameraConnection = CameraConnection.getInstance();

  build() {
    Navigation(this.conn.navStack) {
      HomePageContent()
    }
    .title('镜桥')
    .mode(NavigationMode.Stack)
  }
}
