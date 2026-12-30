# Meridian Design System v2

本文是 Meridian 界面规范的唯一依据。令牌定义在 `lib/ui/theme/meridian_tokens.dart`，`meridian_theme.dart` 已重新导出，页面只需 `import meridian_theme.dart`。新增界面禁止手写离栅格数值（3、5、6、7、9、10、11、13、15、17、18、21、26 等）。

## 一、间距体系（MeridianSpace）

基准为 4pt，常用档位为 8pt 倍数。

| 令牌 | 数值 | 典型用途 |
| --- | --- | --- |
| `xxs` | 4 | 图标与文字间隙、胶囊内纵向内边距、标题与副标题间距 |
| `xs` | 8 | 相关控件间距、胶囊横向内边距、操作按钮间距 |
| `sm` | 12 | 页头元素间距、紧凑卡片内边距 |
| `md` | 16 | 卡片默认内边距、窄屏页面边距、区块内部间距 |
| `lg` | 24 | 宽屏页面边距、弹窗外层内边距 |
| `xl` | 32 | 大区块之间的分隔 |
| `xxl` | 48 | 空白页、引导页的大留白 |

- 页面外边距由 `MeridianTheme.pagePadding(context)` 统一提供：宽度 ≥ 960 为 24，否则为 16。
- `MeridianSpace.cardPadding` 为 16，`MeridianSpace.dialogPadding` 为 24。
- 按钮内边距：横向 16 / 12，纵向 8，最小高度 36。

## 二、圆角阶梯（MeridianRadius）

| 令牌 | 数值 | 用途 |
| --- | --- | --- |
| `xs` | 4 | 复选框、标签页指示条 |
| `sm` | 8 | 徽章、图标按钮、Tooltip、视图切换内层按钮 |
| `md` | 12 | 按钮、输入框、菜单、列表项、分段控件 |
| `lg` | 16 | 卡片、弹窗、舞台容器 |
| `xl` | 24 | 悬浮导航栏、底部弹层 |
| `full` | 999 | 胶囊、进度条、滚动条 |

`MeridianTheme.radiusBadge / radiusControl / radiusCard / radiusStage / radiusFloatingRail` 分别映射到 `sm / md / lg / lg / xl`。每个 `r*` 常量都是 const `BorderRadius`，可直接用于 `BoxDecoration`。

## 三、排版层级（MeridianType）

字号只取整数，共八档。

| 令牌 | 字号 | 字重 | 行高 | 用途 |
| --- | --- | --- | --- | --- |
| `hero` | 32 | w700 | 1.15 | 引导页、关键数字 |
| `display` | 24 | w700 | 1.25 | 桌面页面标题 |
| `headline` | 20 | w700 | 1.3 | 窄屏页面标题、`titleLarge` |
| `title` | 16 | w600 | 1.35 | 区块标题、弹窗标题、空状态标题 |
| `subtitle` | 14 | w600 | 1.4 | 列表主文本、`titleSmall` |
| `body` | 14 | w400 | 1.5 | 正文、说明、输入文本 |
| `label` | 12 | w600 | 1.35 | 胶囊、标签、按钮辅助文字 |
| `caption` | 12 | w400 | 1.4 | 次要说明、时间戳 |

`ThemeData.textTheme` 与上表对齐：`titleLarge 20/w700`、`titleMedium 16/w600`、`titleSmall 14/w600`、`bodyLarge 14/w400`、`bodyMedium 14/w400`、`bodySmall 12/w400`、`labelLarge 14/w600`、`labelMedium 12/w600`、`labelSmall 12/w500`。

数字规范：

- 端口、IP、哈希、日志等定宽内容使用 `MeridianTheme.mono()`，默认 12。
- 延迟、流量、计数等随数据变化的数字使用 `MeridianTheme.tabular()`，默认 14。两者都开启 `tabularFigures`，数字变化时不抖动。

## 四、表面与阴影层级（MeridianElevation）

| 层级 | 实现 | 规则 |
| --- | --- | --- |
| 0 画布 | `scaffoldBackgroundColor` | 页面底色 |
| 1 实色卡片 | `MeridianCard`，`surface = MeridianCardSurface.solid`（默认） | 所有列表、表单、终端内容。1px 描边，无阴影 |
| 2 浮层 | 弹窗、菜单、底部弹层 | 实色表面加描边，不加模糊 |
| 3 玻璃 | `MeridianCardSurface.glass` | 稀缺使用：只用于少量独立悬浮的展示卡片，禁止放进滚动列表，避免大量 BackdropFilter |

- 描边宽度：卡片 `cardBorderWidth = 1.0`，聚焦 `focusBorderWidth = 1.5`。
- 阴影只用于悬浮导航、弹窗等 chrome 层，通过 `MeridianElevation.chromeShadow(dark:, shadowColor:)` 生成。普通卡片不使用阴影。

## 五、图标规范（MeridianIconSize）

统一使用 Material Rounded 图标族（`Icons.xxx_rounded`），不混用 outlined 与 sharp。

| 令牌 | 数值 | 用途 |
| --- | --- | --- |
| `xs` | 14 | 胶囊内图标 |
| `sm` | 16 | 紧凑切换器、行内图标 |
| `md` | 20 | 区块标题、弹窗标题、按钮图标 |
| `lg` | 24 | 导航栏图标 |
| `hero` | 32 | 空状态主图标 |

桌面与移动端同一概念使用同一图标：

| 概念 | 图标 |
| --- | --- |
| 策略组 | `Icons.hub_rounded` |
| 列表视图 | `Icons.view_list_rounded` |
| 网格视图 | `Icons.grid_view_rounded` |
| 关闭 | `Icons.close_rounded` |
| 警告确认 | `Icons.warning_amber_rounded` |
| 普通确认 | `Icons.help_outline_rounded` |

## 六、可用性检查清单

Don Norman 四项：

- 可供性：可点击的元素看起来可点击，使用统一圆角、描边与悬停态，鼠标指针为手形。
- 反馈：每次操作都有可见响应，如选中态、加载态、成功与失败提示。动效遵循 `MeridianMotion`，并尊重系统「减少动效」设置。
- 约束：危险操作用 `showMeridianConfirmDialog(destructive: true)` 二次确认。无效选项置灰并说明原因，不让用户进入死路。
- 映射：控件位置与效果对应，同一概念在桌面与移动端用同一名称和图标。

Steve Krug 三项：

- 不让用户思考：页面标题直接说明用途，按钮文案用动词，同一页只有一个主操作。
- 减少噪音：一个区块只保留一个视觉重点。能删的说明文字、装饰与重复入口直接删掉。
- 可扫读：用层级、留白与分组表达结构，而不是靠加粗与颜色堆叠。

合并前自查：

1. 所有间距、圆角、字号、图标尺寸都来自令牌。
2. 卡片使用默认实色表面，没有新增玻璃卡片。
3. 窄屏（360dp）无溢出，触控目标不低于 36。
4. 明暗两套主题与 Liquid Glass 下对比度足够。
