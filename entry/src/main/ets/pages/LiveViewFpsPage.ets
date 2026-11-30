import { CameraConnection } from '../core/camera/CameraConnection';
import { LiveViewFps } from '../core/camera/LiveViewEngine';
import { Logger } from '../core/util/Logger';
import { fpsLabel } from './ConnStateUi';

const TAG: string = 'LiveViewFpsPage';

/**
 * 取景帧率子页（设置二级菜单「取景 → 取景帧率」）：
 * 三档可选（省电/标准/流畅），点击即时生效并持久化。
 */
@Builder
export function liveViewFpsBuilder() {
  LiveViewFpsPage()
}

@ComponentV2
struct LiveViewFpsPage {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local currentFps: number = LiveViewFps.MID;
  private static readonly FPS_OPTIONS: Array<number> =
    [LiveViewFps.LOW, LiveViewFps.MID, LiveViewFps.HIGH];

  aboutToAppear(): void {
    this.currentFps = this.conn.getLiveViewFps();
  }

  build() {
    NavDestination() {
      Scroll() {
        Column() {
          Column({ space: 8 }) {
            ForEach(LiveViewFpsPage.FPS_OPTIONS, (v: number) => {
              Row() {
                Text(fpsLabel(v))
                  .fontSize(15)
                  .fontColor(this.currentFps === v ? '#2E7D32' : '#333333')
                  .layoutWeight(1)
                if (this.currentFps === v) {
                  Text('✓')
                    .fontSize(15)
                    .fontColor('#2E7D32')
                }
              }
              .width('100%')
              .padding(16)
              .borderRadius(12)
              .backgroundColor(this.currentFps === v ? '#EAF3EB' : '#F7F8FA')
              .onClick(() => {
                this.applyFps(v);
              })
            }, (v: number) => v.toString())
            Text('档位越高画面越流畅，耗电与发热相应增加')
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
    .title('取景帧率')
  }

  private applyFps(fps: number): void {
    this.currentFps = fps;
    this.conn.setLiveViewFps(fps).catch((e: Error): void => {
      Logger.debug(TAG, '保存取景帧率失败: ' + e.message);
    });
  }
}
