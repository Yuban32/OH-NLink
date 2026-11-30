---
title: 路线图
date: 2026-11-29
status: 稳定（Phase 1 冻结）
source: Phase 1 规划会话（用户批准）
owner: OH-NLink 项目
---

# 路线图

## Phase 1（本阶段，冻结范围）

- Wi-Fi 传输层（PTP/IP，TCP 15740，命令 + 事件双通道）✅
- 连接向导、连接状态机、断线重连 ✅
- 相机信息页 ✅
- 遥控拍摄：实时取景 + 点按对焦 + 快门 + 拍后回显 + 参数只读 ✅（拍后回显依赖相机 ObjectAdded 事件，mock 不可验，真机已联调通过见 03 记录 #5/#6）
- 影库：缩略图浏览 + JPEG/RAW 下载 + 存相册 ✅
- 设置 + About 合规页 ✅
- 悬浮页签栏 UI 重构（三页签 + 推入子页，回归矩阵 2026-11-30 通过，见 03 记录 #10）✅
- docs/ 文档集 ✅

Phase 1 遗留（不阻塞发版，真机回归时收口）：横屏拍摄页全屏沉浸（模拟器无旋转，矩阵项 2/5/7）、`FLOATING_BAR_CLEARANCE` 实测定值、mock 无法覆盖项（ObjectAdded 回显、电量/存储实值）。

## Phase 2（规划）

- USB 传输层（PTP over USB bulk 传输，`@ohos.usbManager`；复用 `ICameraTransport` 抽象与上层协议栈）
- 遥控参数调整（光圈/快门/ISO/EV/白平衡，SetDevicePropValue）
- 录像控制
- 间隔延时拍摄（intervalometer）
- 取景性能优化（XComponent + NDK 解码，如帧率不达标）
- 厂商 opcode 表扩展（依据 Phase 1 联调回填数据）

## Phase 3（远期规划）

- 对焦堆栈辅助拍摄
- 更多机型适配（Z6III/Z8/Z9 等，依赖真机验证）
- 多相机配置管理

## 永久排除项（不做）

- **BLE / SnapBridge 配对协议**：私有加密协议，无实现计划；连带 geotag 排除
- 云端服务/账号体系/服务器端组件
- 上传到相机厂商云端

## 设备覆盖目标

| 设备 | 系统 | 覆盖方式 |
|---|---|---|
| Mate 60 Pro | HarmonyOS 6.1.0 | compatibleSdkVersion 下调 |
| Mate 80 Pro Max | HarmonyOS 26 | targetSdkVersion 26.0.0 |
| MatePad 11.5S | HarmonyOS 26 | 平板断点适配 |
| 相机 | Nikon Z50II | Phase 1 联调机型 |
