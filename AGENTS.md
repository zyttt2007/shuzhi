# 蔬知 · AI 代理指令与技术文档

> 本文档面向 AI 编码代理（及新加入的组员），说明本项目的代理指令、技术栈与需求概要。
> 详细产品需求见 [PRD.md](PRD.md)，迭代记录见 PRD.md 第七章。

---

## 一、AI 代理指令（Agent Instructions）

AI 代理在参与本项目开发/维护时，必须遵守以下规则。

### 1. 项目结构（不得随意改动）

```
d:\77\ai web\
├── index.html          # 单文件应用：HTML + CSS + JS 全部在此
├── vegetables.json     # 36 种蔬菜数据（唯一数据源）
├── images/             # 36 张蔬菜图片，文件名 = 蔬菜拼音.jpg
├── assets/             # 音频：bg（背景音乐循环）、correct / wrong（答题音效）
├── PRD.md              # 产品需求文档（含迭代记录）
└── AGENTS.md           # 本文档
```

### 2. 数据规范

- 蔬菜数据只存放在 vegetables.json，**严禁**把数据内联回 index.html（v1.0 曾内嵌 600 行数据，已抽离）；
- 新增蔬菜必须包含全部 16 个字段：name / category / emoji / gradient / image / alias / origin / season / desc / nutrition / benefits / incompatible / compatible / tips / cooking / funFact；
- 新增图片命名用拼音（如 kongxincai.jpg），放入 images/，并同步更新 vegetables.json 的 image 字段。

### 3. 代码规范

- 纯原生 JavaScript（ES6），不引入任何框架/构建工具；
- `renderVegetables()` 函数开头**必须** `grid.innerHTML = ""` 先清空再渲染，防止重复点击筛选时卡片堆叠；
- 音频控制：播放新音效前必须先停止上一段（`stopAllSfx`）；背景音乐播放前必须检查 `bgMusic.paused` 防止重复播放；
- 出题用 `usedQuestions` 数组记录已出过的题目，一轮出完才允许重复。

### 4. 图片与素材规范

- 蔬菜图片必须使用**真实蔬菜照片**，不得使用 AI 生成图、带水印图库缩略图或纯色占位图；
- 图片统一 400px 宽以上，JPG 格式，文件名纯小写拼音；
- 音频文件放 assets/，背景音乐需循环、轻柔，音效需短促（<1 秒）。

### 5. 本地测试流程（改完必测）

1. 用 `server.ps1` 启动本地服务器（http://localhost:8080，**不能**用 file:// 双击打开，fetch 会失败）；
2. 浏览器验证清单：
   - 首页搜索联想正常；
   - 分类筛选（重点抽测：菌菇类 / 花菜类 / 绿叶菜）无重复卡片；
   - 卡片弹窗打开 / 关闭正常，冷知识区块展示；
   - 趣味问答：出题、答题计分、下一题、重置正常；
   - 记忆翻牌：配对、计步、计时、难度切换正常；
   - 音频：🔊 开关切换、背景音乐循环、答题音效触发与停止；
   - 控制台无 404 / JS 报错。

### 6. 部署规范（GitHub Pages）

- 仓库：zyttt2007/shuzhi，部署分支 main，**index.html 必须在仓库根目录**；
- 根目录必须保留 `.nojekyll`（否则 Jekyll 构建失败导致整站 404）；
- 上传使用 GitHub Contents API（GET sha → PUT base64）脚本自动上传，**禁止**用 GitHub 网页拖拽整目录上传（曾导致子目录嵌套、旧图片被误删）；
- 上传后必须验证：线上首页引用新版 + 抽测图片 / 音频 / JSON 均返回 200 + Pages builds latest 状态 built 无 error；
- CDN 有缓存延迟，验证时加随机查询参数（?nocache=xxx）。

### 7. 已知坑（历史教训）

| 坑 | 结论 |
|----|------|
| PowerShell 脚本含中文字面量 | 会编码报错，PS1 脚本必须纯 ASCII |
| PowerShell execution policy 报错 | 是 profile 噪音，不影响执行，忽略 |
| Jekyll 构建失败 → 整站 404 | 根目录加 `.nojekyll` 一劳永逸 |
| 浏览器看到旧版页面 | 缓存问题，`location.reload(true)` 或 Ctrl+F5 |
| 短音效测试显示"未播放" | `play()` 是异步的，同步读 currentTime 会误判，需用事件监听验证 |
| 网页拖拽上传整目录 | 会嵌套子目录 / 误删旧文件，一律走 API 脚本 |

---

## 二、技术栈（Tech Stack）

| 层 | 技术 | 说明 |
|----|------|------|
| 页面结构 | HTML5 | 单文件 index.html，6 个页面区块（首页/大全/相克表/问答/翻牌/关于） |
| 样式 | CSS3 | CSS 变量主题、Grid/Flex 布局、3D 翻牌（preserve-3d + rotateY）、卡片 hover 动画 |
| 交互逻辑 | 原生 JavaScript (ES6) | 无框架、无构建、无依赖 |
| 数据 | JSON + fetch | vegetables.json 异步加载，含容错提示 |
| 音频 | HTML5 Audio API | 背景音乐 loop 循环 + 答题音效，localStorage 记忆开关状态 |
| 本地开发 | PowerShell HTTP 服务器 | server.ps1，端口 8080 |
| AI 开发模式 | vibe-coding | Trae AI 代理辅助写码，组员核对需求、阅读代码、测试修复 |
| 部署 | GitHub Pages | main 分支根目录 + .nojekyll |
| 自动上传 | GitHub Contents API / Git Trees API | PowerShell 脚本 + repo 权限 Token（30 天轮换） |
| 测试 | Trae browser-use 自动化 + 手工 | 浏览器交互测试、Console 检查、API 状态验证 |

---

## 三、需求文档（Requirements 概要）

### 背景与目标

面向大众的蔬菜科普图鉴网站：查蔬菜、看营养、避相克、玩小游戏。纯静态免费部署，手机电脑都能用。

### 功能需求（v2.0）

| 编号 | 功能 | 要点 |
|------|------|------|
| F1 | 数据层 | 36 种蔬菜 × 16 字段，独立 vegetables.json，含趣味冷知识 funFact |
| F2 | 分类筛选 | 8 大分类按钮（绿叶菜/瓜茄类/根茎类/菌菇类/豆类/花菜类等），先清空再渲染 |
| F3 | 详情弹窗 | 点击卡片弹出，含趣味冷知识区块，✕ / 遮罩关闭 |
| F4 | hover 动画 | 卡片上浮 + 图片放大 1.08 + 标题变色 |
| F5 | 食物相克查询 | 两食材对查，三种结果状态，联想输入 |
| F6 | 音频系统 | 背景音乐轻柔循环 + 手动开关；答对/答错音效立刻播放；全局 🔊/🔇 一键开关全部声音，localStorage 记忆 |
| F7 | 趣味问答游戏 | 随机出题（家族/产地/季节/营养/功效线索）、4 选 1、计分连击、防重复出题、重置 |
| F8 | 记忆翻牌游戏 | 6/8/12 对三种难度、计步计时、配对动画 |

### 非功能需求

- 兼容性：现代浏览器直接打开，无需安装；
- 容错：fetch 失败 / 图片加载失败均有友好回退；
- 可维护性：加蔬菜只改 vegetables.json + images/，不动代码；
- 性能：单文件 < 60KB，图片按需加载。

### 测试记录

见 [PRD.md](PRD.md) 第五章测试表；迭代与 bug 修复记录见 PRD.md 第七章。
