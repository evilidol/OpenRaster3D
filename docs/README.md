# OpenRaster3D 工程文档索引

本目录按“工程目标 → 详细设计 → 分阶段实现与验收”组织，方便项目审查、复现与后续扩展。

## 核心工程文档（中文，审查主入口）

| 文档 | 内容摘要 | 适用对象 |
| :--- | :--- | :--- |
| [00_工程目标与总体设计.md](00_工程目标与总体设计.md) | 工程目标与非目标边界、总体系统架构、定点算术与 Top-Left 数学约定、二进制命令流协议、性能与带宽预算 | 架构审查、产品评审 |
| [01_核心模块详细设计.md](01_核心模块详细设计.md) | 5 个 RTL 核心模块（含 16 拍可综合除法器）设计、C++ Golden 与 `xsim`/Verilator 差分台、ZC706 HDMI 彩条子系统与实测综合数据 | RTL / 验证审查 |
| [02_分阶段实现步骤与验收标准.md](02_分阶段实现步骤与验收标准.md) | Phase 1–4 逐步骤实现清单、执行命令、量化验收标准、当前状态与后续演进方向 | 进度审计、上板联调 |

## 英文对外文档（面向 GitHub 全球社区）

- [../README.md](../README.md)：仓库首页、实测渲染与覆盖热图对比、综合资源表与快速开始
- [architecture.md](architecture.md)：英文版精简架构规范
- [roadmap_mvp.md](roadmap_mvp.md)：英文版 10 工作日 MVP 路线图
- [../boards/zc706/README.md](../boards/zc706/README.md)：ZC706 实测硬件规格与上板说明
- [../boards/zc706/hdmi_colorbar/adv7511_i2c_regs.md](../boards/zc706/hdmi_colorbar/adv7511_i2c_regs.md)：ZC706 ADV7511 720p60 I²C 初始化寄存器表
