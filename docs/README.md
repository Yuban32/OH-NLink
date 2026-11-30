# 镜桥（LensBridge）文档中心

> 项目仓库名 `OH-NLink`，应用展示名 **镜桥**（英文 LensBridge）。
> 一句话简介：适用于尼康 Z 系列微单相机的第三方连接与遥控工具（HarmonyOS 手机/平板），Phase 1 基于 Wi-Fi PTP/IP 协议。

## 阅读顺序

| 序号 | 文档 | 内容 | 性质 |
|---|---|---|---|
| 01 | [01-requirements.md](./01-requirements.md) | 需求分析：目标、功能优先级、差异化定位、Non-goals | 稳定 |
| 02 | [02-solution-design.md](./02-solution-design.md) | 方案设计：连接流程、协议栈、架构、页面、权限 | 稳定 |
| 03 | [03-ptp-protocol-notes.md](./03-ptp-protocol-notes.md) | PTP/IP 协议参考：包格式、常量表、厂商 opcode | **活文档（联调回填）** |
| 04 | [04-compliance.md](./04-compliance.md) | 合规与法律风险清单（C1–C8）、上架物料 | 活文档（状态更新） |
| 05 | [05-verification.md](./05-verification.md) | 验证清单：单测/静态检查/真机/相机联调 | **活文档（结果回填）** |
| 06 | [06-roadmap.md](./06-roadmap.md) | 路线图：Phase 1/2/3 与永久排除项 | 稳定 |

## 关键决策速览

1. **传输**：Wi-Fi PTP/IP（TCP 15740，命令 + 事件双通道）优先；USB PTP 为 Phase 2；传输层抽象 `ICameraTransport` 保证复用
2. **BLE/SnapBridge 配对**：永久排除（私有加密协议 + 合规风险），连带 geotag 排除
3. **协议基础**：仅基于公开标准 PTP（ISO 15740）与 PTP/IP；不逆向任何厂商私有协议
4. **命名**：应用展示名「镜桥 / LensBridge」，不含厂商商标；市场简介用描述性合理使用句式
5. **设备覆盖**：Mate 60 Pro（HarmonyOS 6.1.0）/ Mate 80 Pro Max / MatePad 11.5S；`compatibleSdkVersion` 已下调以覆盖 6.1.0
6. **相机联调机型**：Nikon Z50II（厂商扩展 opcode 必须真机验证，采用"运行时发现 + 常量表预置 + 回填"策略）
7. **合规基线**：无服务器、不收集上传用户数据、权限最小化、素材全自绘

## 实施规范

- ArkTS V2 状态管理（`@ObservedV2/@Trace/@Local`），严禁 `any`/`unknown`/`as` 断言/动态属性访问
- 新增代码全部位于 `entry/src/main/ets/` 分层目录（core/pages/components/model）
- 每次联调后按"追加实测记录块"方式回填 03/05，不改写历史结论
