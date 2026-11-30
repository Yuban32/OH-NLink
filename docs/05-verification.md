---
title: 验证清单
date: 2026-11-29
status: 活文档（每项验证后回填结果，追加不改写）
source: Phase 1 规划会话（用户批准）
owner: OH-NLink 项目
---

# 验证清单（Phase 1）

## 1. 文档完整性

- [ ] `docs/README.md` 索引可到达全部文档（7 篇齐全）
- [ ] 活文档（03/05）含"实测记录"占位小节

结果：（待填）

## 2. 编译

- [ ] DevEco 构建 HAP（debug）无错误

结果：（待填）

## 3. 静态检查

- [ ] `devecocli check arkts` 无 ArkTS 违规

结果：（待填）

## 4. 单元测试

- [ ] PacketCodec 往返单测通过
- [ ] ByteReader 边界单测通过
- [ ] 事务匹配单测通过

结果：（待填）

## 5. 真机 UI（三台设备均可安装）

- [ ] Mate 60 Pro（HarmonyOS 6.1.0）：安装、启动、向导三步
- [ ] Mate 80 Pro Max：安装、启动、向导三步
- [ ] MatePad 11.5S：安装、启动、双栏断点
- [ ] 断 Wi-Fi 重连流程
- [ ] 深色模式

结果：（待填）

## 6. 相机联调（Nikon Z50II）

操作路径：相机菜单 → 连接至智能设备(Wi-Fi) → 建立；手机连接相机 AP；App 内完成：

- [ ] TCP 探测 + PTP/IP 握手（InitCommand/InitEvent）
- [ ] GetDeviceInfo / OpenSession
- [ ] 相机信息页（型号/电量/存储）
- [ ] 实时取景（记录实测帧率）
- [ ] 点按对焦（AfDrive）
- [ ] 快门拍摄 + 拍后回显
- [ ] 缩略图浏览
- [ ] JPEG 下载 + 存相册
- [ ] NEF 下载（分块/进度/取消）

记录要求：每项通过后把实际 OperationsSupported、厂商 opcode 行为、帧率数据回填 `docs/03-ptp-protocol-notes.md` 第 7 节，并把代码常量表注释同步更新。

结果：（待填）

## 7. 合规自检

按 `docs/04-compliance.md` 自检清单执行。

结果：（待填）

## 8. 回归

- [ ] 断线重连状态机不卡死
- [ ] 后台切换（取景停/复）不崩溃
- [ ] 下载取消不残留脏状态

结果：（待填）

## 实测记录块模板（追加用）

```
### 记录 #N
- 日期 / 设备 / 版本：
- 验证项：
- 结果：通过 / 失败
- 失败现象与 hilog 摘要：
- 处理：
```
