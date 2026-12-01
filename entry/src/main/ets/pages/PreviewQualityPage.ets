import { CameraConnection } from '../core/camera/CameraConnection';
import { Logger } from '../core/util/Logger';
import { PreviewQuality } from '../model/CameraTypes';
import { previewQualityLabel } from './ConnStateUi';

const TAG: string = 'PreviewQualityPage';

/**
 * 大图预览质量子页（设置二级菜单）：
 * 四档可选（低/中/高/原图），点击即时生效并持久化；默认「中」。
 * 低=缩略图秒开（不下载原图）；中=≤1440px 降采样；高=屏幕物理像素；原图=全分辨率。
 */
@Builder
export function previewQualityBuilder() {
  PreviewQualityPage()
}

@ComponentV2
struct PreviewQualityPage {
  conn: CameraConnection = CameraConnection.getInstance();
  @Local current: number = PreviewQuality.MEDIUM;
  private static readonly OPTIONS: Array<number> =
    [PreviewQuality.LOW, PreviewQuality.MEDIUM, PreviewQuality.HIGH, PreviewQuality.ORIGINAL];

  aboutToAppear(): void {
    this.current = this.conn.previewQuality;
  }

  build() {
    NavDestination() {
      Scroll() {
        Column() {
          Column({ space: 8 }) {
            ForEach(PreviewQualityPage.OPTIONS, (v: number) => {
              Row() {
                Text(previewQualityLabel(v))
                  .fontSize(15)
                  .fontColor(this.current === v ? '#2E7D32' : '#333333')
                  .layoutWeight(1)
                if (this.current === v) {
                  Text('✓')
                    .fontSize(15)
                    .fontColor('#2E7D32')
                }
              }
              .width('100%')
              .padding(16)
              .borderRadius(12)
              .backgroundColor(this.current === v ? '#EAF3EB' : '#F7F8FA')
              .onClick(() => {
                this.apply(v);
              })
            }, (v: number) => v.toString())
            Text('档位越高越清晰，加载时间与内存相应增加；「低」直接使用缩略图秒开')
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
    .title('大图预览质量')
  }

  private apply(v: number): void {
    this.current = v;
    this.conn.setPreviewQuality(v).catch((e: Error): void => {
      Logger.debug(TAG, '保存预览质量失败: ' + e.message);
    });
  }
}
