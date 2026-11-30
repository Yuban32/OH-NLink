/**
 * 关于页（docs/02 第 5 节路由表 About，文案依据 docs/04 合规与隐私设计）：
 * 应用名「镜桥」、第三方工具声明、免责声明、隐私说明、权限用途说明。
 */
@Builder
export function aboutBuilder() {
  AboutPage()
}

@ComponentV2
struct AboutPage {
  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 16 }) {
          Column({ space: 8 }) {
            Text('镜桥 LensBridge')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor('#333333')
            Text('适用于尼康 Z 系列微单相机的第三方连接与遥控工具')
              .fontSize(13)
              .fontColor('#888888')
              .textAlign(TextAlign.Center)
            Text('内部预览版 · Phase 1')
              .fontSize(12)
              .fontColor('#AAAAAA')
          }
          .width('100%')
          .padding({ top: 8, bottom: 8 })
          .alignItems(HorizontalAlign.Center)

          this.textCard('第三方工具声明',
            '镜桥是一款独立开发的第三方应用程序，并非尼康官方产品，与尼康株式会社（Nikon Corporation）不存在隶属、合作或授权关系。Nikon、尼康及 Z 系列产品名称为其各自所有者的商标，本应用仅在说明设备兼容性时进行描述性使用。')

          this.textCard('免责声明',
            '本应用通过标准 PTP/IP 协议与相机通信，不同机型与固件版本的功能可用性可能存在差异。请在遵守当地法律法规的前提下使用本应用；使用遥控拍摄功能时，请注意相机稳定与周边人员安全。因相机固件差异导致的连接失败或功能不可用，本应用不作保证。')

          this.textCard('隐私说明',
            '本应用不收集、不上传任何用户数据。照片影像仅在您主动操作下载时传输，并保存在本机应用缓存目录；Wi-Fi 与网络信息仅用于在本地局域网内发现和连接您的相机。')

          this.textCard('权限用途',
            '网络权限：与相机建立 PTP/IP 连接，浏览与下载照片；\nWi-Fi 信息权限：读取本机网络状态以探测相机地址；\n媒体写入权限：将您下载的照片保存到本机。')
        }
        .width('100%')
        .padding(16)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .title('关于')
  }

  @Builder
  textCard(title: string, content: string) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#333333')
        .alignSelf(ItemAlign.Start)
      Text(content)
        .fontSize(13)
        .fontColor('#666666')
        .lineHeight(20)
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor('#F7F8FA')
    .alignItems(HorizontalAlign.Start)
  }
}
