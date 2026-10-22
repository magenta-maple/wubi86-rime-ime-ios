# wubi86-rime-ime-ios 实施计划（无 Lua、仿系统键盘）

## 0. 目标与硬约束

- 目标
  - 做一款 iOS 五笔输入法：Rime 内核 + `rime-wubi86-jidian` 方案。
  - 键盘界面、交互、触感尽量贴近系统输入法。
  - 支持自定义能力：手动造词并写入用户词库。
- 硬约束
  - 不使用 `librime-lua`（不编译、不链接、不启用 Lua 相关 filters/translators）。
  - 不使用任何私有 API，保证可上架。
  - 方案 `schema_id` 固定为 `wubi86_jidian`。

---

## 1. 里程碑

### M1：仿系统键盘壳（不接 Rime）

- 交付
  - `UIInputViewController` 驱动的 UIKit 自绘键盘。
  - 三页键盘：字母/数字/符号。
  - 深浅色模式、键帽按下态、按键预览气泡。
  - 系统点击音 + 触感反馈。
- 验收
  - 视觉与系统键盘主布局一致（间距、圆角、字号、行高）。
  - 点击延迟无明显卡顿，连击输入稳定。

### M2：上屏链路（英文直出）

- 交付
  - 基础上屏：`insertText` / `deleteBackward` / 地球键切换。
  - 删除键长按连删；`returnKeyType` 自适配文案。
- 验收
  - 任意 App 文本框中稳定输入与删除。
  - 键盘切换行为与系统一致。

### M3：Rime 内核接入（无 Lua）

- 交付
  - 自编译 `librime` 静态库/xcframework（关闭 Lua 插件）。
  - `RimeBridge.mm` 封装：初始化、建会话、按键处理、候选读取、提交读取。
  - 内置 `rime-wubi86-jidian` 方案文件并部署。
- 验收
  - 成功 `select_schema("wubi86_jidian")`。
  - 五笔编码→候选→上屏闭环跑通。

### M4：候选栏与体验优化

- 交付
  - 编码区 + 横向候选栏（支持翻页、点击上屏）。
  - 与系统键盘风格统一（高度、颜色、分割线、动画）。
  - 候选刷新与滚动位置保持策略（避免跳动）。
- 验收
  - 常见输入场景候选稳定，不闪烁不回跳。
  - 快速连打时 UI 不掉帧。

### M5：造词功能（首个自定义能力）

- 交付
  - 键盘内入口：将词条写入 `wubi86_jidian_user.dict.yaml`（或 `_hamster` 文件）。
  - 主 App 管理页：新增、删除、导入导出用户词。
  - 触发部署并刷新会话生效。
- 验收
  - 新造词可立即参与候选。
  - 重启键盘/重启手机后词条仍存在。

### M6：稳定性与上架准备

- 交付
  - 内存优化（词库预编译、缓存策略、低内存回收）。
  - Full Access 开关下的降级逻辑（无完全访问也可基础输入）。
  - 隐私说明、容器 App 实质功能完善。
- 验收
  - 旧机型真机压测不频繁被系统回收。
  - TestFlight 可稳定日常输入。

---

## 2. 代码结构建议

```text
wubi86-rime-ime-ios/
├─ App/                         # 容器 App：设置、词库管理、部署
├─ KeyboardExtension/
│  ├─ KeyboardViewController.swift
│  ├─ UI/
│  │  ├─ SystemLikeKeyboardView.swift
│  │  ├─ KeyCapView.swift
│  │  ├─ CandidateBarView.swift
│  │  └─ PopupPreviewView.swift
│  ├─ Input/
│  │  ├─ KeyEventMapper.swift
│  │  ├─ InputFeedback.swift
│  │  └─ TextProxyAdapter.swift
│  └─ Engine/
│     ├─ RimeEngine.swift       # 协议
│     ├─ RimeEngineStub.swift   # M1-M2 使用
│     ├─ RimeEngineLibrime.swift
│     └─ RimeBridge.mm          # ObjC++ 封装 C API
├─ Shared/
│  ├─ Lexicon/
│  │  ├─ UserDictWriter.swift
│  │  └─ DictModels.swift
│  └─ Config/
│     └─ AppGroupPaths.swift
└─ Resources/Rime/
   └─ rime-wubi86-jidian/...    # 内置方案资源
```

---

## 3. 技术决策清单

- UI
  - 纯 UIKit，自绘键帽与候选条。
  - 不采用 KeyboardKit 作为终态渲染层。
- 引擎
  - 使用 `rime/librime`，禁用 Lua 相关模块。
  - 仅保留当前方案需要的组件，控制体积。
- 方案
  - 采用 `rime-wubi86-jidian` 全量资源，首期启用主方案与必要词典。
- 数据
  - App Group 共享目录保存用户词、部署产物与配置。
- 反馈
  - `playInputClick()` + `UIImpactFeedbackGenerator`。

---

## 4. 关键风险与应对

- 风险 1：无法 100% 像素级复制系统私有行为
  - 应对：定义“可感知一致”标准（布局、反馈、关键交互一致）。
- 风险 2：扩展内存预算低，可能被系统回收
  - 应对：禁 Lua、词库预编译、按需加载、低内存主动释放。
- 风险 3：Full Access 关闭导致共享目录能力受限
  - 应对：提供只读内置方案降级路径，必要操作引导用户开启。
- 风险 4：造词写入与部署时机导致输入卡顿
  - 应对：写词与部署异步化；输入主线程只做最小操作。

---

## 5. 测试计划（真机优先）

- 功能测试
  - 五笔编码、候选、翻页、上屏、删除、切换中英。
  - 造词新增/删除/重启后持久化。
- 体验测试
  - 快速连击、长按删除、切页手感、触感节奏。
  - 深浅色模式、横竖屏与不同尺寸机型。
- 稳定性测试
  - 长时间输入内存趋势、前后台切换、低内存告警后恢复。
- 兼容测试
  - 常见宿主 App（微信、备忘录、浏览器、搜索框等）。

---

## 6. 近期执行顺序（建议）

1. ~~先做 M1：仿系统壳 + 触感/音效调教。~~ ✅  
2. ~~再做 M2：完整上屏行为。~~ ✅  
3. ~~接 M3：无 Lua 的 librime 接入。~~ ✅（ghostflyby librime-static，无 Lua）  
4. ~~做 M4：候选体验打磨。~~ ✅  
5. ~~做 M5：造词功能闭环。~~ ✅  
6. 最后 M6：真机压测与上架准备。  

> 备注：已切换到 KyleBing 个人 Team（`4J6QFDHMK2`）。键盘面板背景透明以贴近系统。需开启「允许完全访问」以使用 App Group 词库与造词。

---

## 7. 完成标准（Definition of Done）

- 键盘在主流 iPhone 真机可稳定输入五笔，体验接近系统键盘。
- `wubi86_jidian` 方案默认可用，候选与上屏正确。
- 造词功能可用且可持久化。
- 无 Lua 依赖，构建与运行链路可重复。
- 具备基础文档、隐私说明与可上架的容器 App 功能。

