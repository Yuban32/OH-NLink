import { SymbolGlyphModifier, uiMaterial } from '@kit.ArkUI';
import { CameraConnection } from '../core/camera/CameraConnection';
import { ConnState } from '../model/CameraTypes';
import { Logger } from '../core/util/Logger';
import { WizardTab } from './ConnectWizardPage';
import { GalleryTab } from './GalleryPage';
import { SettingsTab } from './SettingsPage';
import { ShootTab } from './RemoteControlPage';

const TAG: string = 'Index';

/**
 * 应用主入口（docs/02 第 5 节）：悬浮式底部页签宿主。
 * - API 26 barFloatingStyle：智感握持（adaptToHandedness，不支持设备回落底部）
 *   + 沉浸光感（ImmersiveMaterial lightEffect，isImmersiveMaterialSupported 运行时守卫）
 * - 页签 0 随连接状态动态：未连接=连接向导（应用入口默认）/ 已连接=拍摄（入口默认遥控拍摄）
 * - 页签 1=影库、页签 2=设置恒定；子页经系统路由表 router_map.json 按名压栈
 * - 离开拍摄页签时停取景流（Tabs.onChange）；进入由 ShootTab 的 isTabActive 监听开流
 */
@Entry
@ComponentV2
struct Index {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local currentIndex: number = 0;
  @Local floatingStyle: FloatingTabBarStyle = { adaptToHandedness: true };

  aboutToAppear(): void {
    const style: FloatingTabBarStyle = { adaptToHandedness: true };
    if (uiMaterial.isImmersiveMaterialSupported()) {
      style.systemMaterial = new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.REGULAR,
        lightEffect: { color: Color.White }
      });
    }
    this.floatingStyle = style;
  }

  isOnline(): boolean {
    return this.conn.state === ConnState.Ready || this.conn.state === ConnState.LiveViewActive;
  }

  build() {
    Navigation(this.conn.navStack) {
      Tabs({ barPosition: BarPosition.End }) {
        TabContent() {
          if (this.isOnline()) {
            ShootTab({ isTabActive: this.currentIndex === 0 })
          } else {
            WizardTab()
          }
        }
        .tabBar(this.tabZeroBar())

        TabContent() {
          GalleryTab()
        }
        .tabBar(this.barOf($r('sys.symbol.rectangle_stack'), '影库'))

        TabContent() {
          SettingsTab()
        }
        .tabBar(this.barOf($r('sys.symbol.gearshape'), '设置'))
      }
      .barOverlap(true)
      .barFloatingStyle(this.floatingStyle)
      .width('100%')
      .height('100%')
      .onChange((index: number) => {
        this.onTabChanged(index);
      })
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideToolBar(true)
    .width('100%')
    .height('100%')
  }

  /** 页签 0 动态图标文案：未连接=向导（wand_and_stars）/ 已连接=拍摄（camera） */
  private tabZeroBar(): BottomTabBarStyle {
    const icon: Resource = this.isOnline() ? $r('sys.symbol.camera') : $r('sys.symbol.wand_and_stars');
    const text: string = this.isOnline() ? '拍摄' : '连接向导';
    return this.barOf(icon, text);
  }

  /** 底部页签构造：Symbol 图标 + 文案，选中态应用绿（TabBarSymbol 为数据对象，字面量构造） */
  private barOf(icon: Resource, text: string): BottomTabBarStyle {
    const symbol: TabBarSymbol = {
      normal: new SymbolGlyphModifier(icon),
      selected: new SymbolGlyphModifier(icon).fontColor(['#2E7D32'])
    };
    return new BottomTabBarStyle(symbol, text);
  }

  /** 离开拍摄页签时停止取景流；进入页签 0 的开流由 ShootTab（isTabActive 监听）负责 */
  private onTabChanged(index: number): void {
    Logger.debug(TAG, '页签切换: ' + this.currentIndex + ' -> ' + index + '（状态 ' + this.conn.state + '）');
    if (index !== 0 && this.currentIndex === 0) {
      if (this.conn.state === ConnState.LiveViewActive) {
        this.conn.stopLiveView().catch((e: Error): void => {
          Logger.debug(TAG, '切页签停止取景失败: ' + e.message);
        });
      }
    }
    this.currentIndex = index;
  }
}
