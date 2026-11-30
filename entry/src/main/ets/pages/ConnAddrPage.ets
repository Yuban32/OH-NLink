import { AppSettings } from '../core/util/AppSettings';
import { Logger } from '../core/util/Logger';

const TAG: string = 'ConnAddrPage';

/**
 * 相机地址子页（设置二级菜单「连接 → 相机地址」）：
 * 调试用相机地址编辑，提交/失焦时持久化。
 * 非法格式连接时被忽略，自动落回探测（docs/03 记录 #2）。
 */
@Builder
export function connAddrBuilder() {
  ConnAddrPage()
}

@ComponentV2
struct ConnAddrPage {
  @Local debugAddr: string = '';

  aboutToAppear(): void {
    AppSettings.getString(getContext(this), AppSettings.KEY_DEBUG_CAMERA_ADDR, '').then((v: string): void => {
      this.debugAddr = v;
    });
  }

  build() {
    NavDestination() {
      Scroll() {
        Column() {
          Column({ space: 12 }) {
            Text('填写后优先连接该地址，失败再自动探测网关。适用于相机加入局域网（地址非网关）或模拟器联调场景；留空恢复自动探测。')
              .fontSize(13)
              .fontColor('#666666')
              .lineHeight(19)
            TextInput({ text: this.debugAddr, placeholder: '192.168.1.1 或 192.168.1.1:15740' })
              .fontSize(14)
              .height(44)
              .backgroundColor('#FFFFFF')
              .onChange((v: string) => {
                this.debugAddr = v;
              })
              .onSubmit(() => {
                this.applyDebugAddr();
              })
              .onBlur(() => {
                this.applyDebugAddr();
              })
            Text('修改在下次连接时生效')
              .fontSize(12)
              .fontColor('#AAAAAA')
          }
          .width('100%')
          .constraintSize({ maxWidth: 560 })
          .padding(16)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .title('相机地址')
  }

  /** 调试用相机地址：提交/失焦时持久化 */
  private applyDebugAddr(): void {
    AppSettings.putString(getContext(this), AppSettings.KEY_DEBUG_CAMERA_ADDR, this.debugAddr.trim());
    Logger.debug(TAG, '相机地址已保存');
  }
}
