---
name: tide-svg
description: 生成适用于 Tide 的透明底、currentColor 极简 SVG 图标或素描图（支持根据参考图片或文字描述生成）。当用户要在 Tide 项目中新增/重绘 SVG 图标、把图片转成简洁 SVG 素描图、或要求生成透明底 currentColor 矢量图时使用。
---

# Tide SVG 生成规范

为 Tide（macOS 启动器）生成干净、轻量、可随主题自动变色的 SVG 资产。

## 核心硬性规范

1. **透明底色**：禁止添加背景矩形或背景填充层（不要 `bg` 填充色块）。
2. **统一使用 `currentColor`**：所有 `stroke`、`fill` 只能使用 `currentColor` 或 `none`，禁止写死 `#hex`、`rgb()`、`white`、`black` 等具体色值。
   - 层次、毛流、阴影与主次对比一律通过 `stroke-width`、`opacity`、`fill-opacity` 区分。
   - 需要“高光/挖空”效果（如眼睛高光）时，使用 `fill-rule="evenodd"` 在路径中真实镂空，确保深浅主题下都透出真实底色。
3. **仅使用基础矢量元素**：优先只使用 `path`、`circle`、`ellipse`、`line`；禁止嵌入位图、`<filter>`、`<mask>` 或复杂渐变。
4. **语义化分组**：素描/插画图使用清晰的 `<g id="...">` 分组（如 `shading`、`outline`、`features`、`whiskers`、`floor`）；极简 24×24 图标保持单层简洁路径即可。
5. **正向视角**：若用户提供参考图片且存在 90°/180° 旋转，先在脑中扶正为自然观看方向再绘制，并在回复中简短说明。

## 两种常用规格

根据用途选择对应规格（用户明确指定时以用户为准）：

### 1. 正方形素描 / 插画图标（从照片或复杂主体转绘）
- `viewBox="0 0 512 512" width="512" height="512"`
- 风格：手绘铅笔/钢笔极简素描风，线条细腻流畅、略带自然粗细变化（`stroke-linecap="round" stroke-linejoin="round"`）。
- 取舍：保留主体最核心的标志性特征与神态，省略或极度弱化杂乱背景，仅保留必要轮廓与轻排线阴影。
- 线条与透明度参考：
  - 主轮廓 / 关键五官：`stroke-width="2.0~4.2"`，`opacity="1"`
  - 次要轮廓 / 毛须：`stroke-width="1.0~1.8"`，`opacity="0.6~0.88"`
  - 排线阴影 / 接触阴影：`stroke-width="0.8~1.2"`，`opacity="0.22~0.5"`
  - 局部淡填充（如鼻头、虹膜）：`fill="currentColor" fill-opacity="0.1~0.22"`

### 2. 标准 UI 线性图标（内置工具/命令图标，如 `assets/icons/wave.svg`）
- `viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"`
- 风格：极简几何线条，留出 2px 左右安全边距，路径尽可能精简。

## 输出与保存位置

- **用户只要求预览/代码**：直接输出完整、可独立渲染的 `<svg>` 代码。
- **Tide 内置图标**：保存到 `assets/icons/<kebab-name>.svg`（新建内置图标如需在应用内下拉菜单出现，按需提示同步代码中的内置图标列表）。
- **Tide 本地图标**：保存到 `~/Library/Application Support/Tide/icons/<name>.svg`。
- **用户指定路径**（如 `~/Downloads/`）：直接保存到指定路径。

## 生成步骤

1. 判断来源与规格：参考图转绘（素描风 `512×512`）或功能图标（线性 `24×24`）。
2. 若为参考图，先确认朝向、主体比例、最传神的特征与可省略的背景。
3. 编写 SVG（严格遵守上述透明底 + `currentColor` + 基础元素约束）。
4. 输出前快速自检：
   - [ ] 不含任何硬编码颜色值（`#`、`rgb`、`white`、`black`）
   - [ ] 不含背景填充层
   - [ ] 高光/负空间在深浅背景下都正常透出（未用白色覆盖）
   - [ ] 主体居中、比例协调、无多余节点或未闭合标签
   - [ ] 仅使用基础矢量元素，可直接独立渲染
5. 写入目标文件（如有）并向用户简短汇报文件路径与关键设计取舍。
