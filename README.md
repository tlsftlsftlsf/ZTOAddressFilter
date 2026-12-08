# ZTOAddressFilter (v2.3.1)

中通「掌中通」（`com.zto.zzt`）原生 iOS 越狱有发未派效率增强插件，免代理、免 MitM 证书直接 Hook `NOT_DISPATCH_DETAIL_BUILD_LIST`。

## v2.3.1 核心特性
- **不在关键词列表里的包裹自动置顶（不过滤隐藏）**：
  - 保留全部包裹，将**不在本片区关键词列表里的数据置顶显示在最上方**，方便一眼排查非本片区/错分件；本片区包裹紧随其后完整展示。
- **时效件 / 增值件 / 重件自动排序 + 干净高亮**：
  - 组内自动按 **时效件 → 增值件 → 重件（默认 `>3kg`，可自定义）→ 重量降序** 排列。
  - **时效件与增值件保持掌中通原始卡片与原生标签显示**（不附加 `⚡时效`/`💎增值`，不显示 `⭐片区`）；仅重点高亮 **`⚠️非片区`** 与 **`⚖️重件Xkg`**。
- **仅在「有发未派」页显示的极简配置入口**：
  - 仅点击进入「有发未派」后显示无文字的极简圆形齿轮入口（支持拖拽吸边、长按半隐藏贴边），返回首页或切到其他页面自动隐藏。
  - 点击打开原生可视化配置面板，免重编、免重启实时编辑关键词（快捷添加 / 多行编辑 / 复制 / 剪贴板导入 / 恢复默认）、重件阈值、Bark Key、各项开关与运行日志。
- **Bark 推送与双层去重**：
  - 异步推送非关键词件与重件/时效/增值明细（含一键复制清单），并内置双层 Session 去重防重复推送。

## 编译打包
```bash
chmod +x build_all.sh layout/DEBIAN/postinst
./build_all.sh
```
生成产物位于 `packages/`：
- **Rootless 无根越狱（Dopamine / palera1n）**：`com.tlsf.ztoaddressfilter_2.3.1_iphoneos-arm64.deb`
- **RootHide 隐根越狱（Dopamine RootHide）**：`com.tlsf.ztoaddressfilter_2.3.1_iphoneos-arm64e.deb`
