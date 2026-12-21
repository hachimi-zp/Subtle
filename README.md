# Subtle · 潜幕

**Subtle English subtitles as you type.**  
给日常中文打字配上一条润物细无声的双语电影字幕，现已原生支持 **macOS** 与 **Windows**。

不换输入法、不打卡、不做题——平时去微信、飞书、文档、浏览器正常打中文，屏幕底部安静浮现地道英文，靠余光高频曝光自然记住单词和句型。

---

## 核心特性

* **零打扰电影字幕体验**：全局置顶、鼠标穿透、绝不抢焦点；长段英文自动多行舒展换行；默认常驻底部不突然消失。
* **三层翻译引擎**
  * **L1 本地词库 & 高频口头禅（< 5ms · 离线免费）**：内置 80,000+ 精洗中英词典与 130+ 组中文口头禅多版本静默轮换（每次打「没问题」「辛苦了」「交给我」都会悄悄换一种母语说法），自动过滤超简单虚词防视觉疲劳。
  * **L2 免费基础整句层（开箱即用）**：macOS 优先支持系统原生 Apple 离线翻译；双端内置免配置在线整句兜底与**中文口语/弹幕热词增强**（避免把「我去」直译成 `I'll go`）。
  * **L3 AI 地道精翻（强烈推荐 DeepSeek API）**：如需真正母语级口语、弹幕梗、职场表达和暖金色单点关键词高亮，在 **设置 → 翻译引擎** 粘贴 DeepSeek API Key 即可一键开启（亦支持通义千问、智谱 GLM、OpenAI、Gemini、本地 Ollama）。
* **极简主页 + 独立偏好设置 + 3 步新手引导**：主页面清爽克制；在设置里可自由调节**下方框体透明度（0%～100%，0% 即纯透明无框电影字幕）**、**7 款字幕字体**、字号、距底部高度、停留秒数或常驻模式。
* **默认隐私护盾**：自动跳过密码框、密码管理器（1Password / KeePass / 钥匙串），以及手机号、银行卡、验证码、API Key。

---

## 下载与构建

### 直接下载成品（推荐非技术用户）
前往本仓库的 **Actions → 最新一次 `Build Subtle (Windows & macOS)`**，直接下载 Artifacts：
* **Windows**：下载 `Subtle-Windows-x64.zip`，解压后双击 **`Subtle.exe`** 即可使用（无需额外安装 .NET 运行库，关闭窗口自动隐藏到右下角托盘）。
* **macOS**：下载 `Subtle-macOS-arm64.zip`，解压后打开 **`Subtle.app`**，在系统设置 → 隐私与安全性 → 辅助功能中勾选 Subtle 即可全局生效。

### 本地源码构建

#### macOS (Swift 6 / macOS 15+)
```bash
cd macos && swift run SubtleSelfTest
./scripts/build_mac_app.sh
open dist/Subtle.app
```

#### Windows (.NET 8 SDK / Windows 10 & 11)
```powershell
.\scripts\build_windows.ps1
```

---

## 项目结构

```text
Subtle/
├── shared/                # macOS 与 Windows 100% 共享的语言大脑（词典、口头禅轮换、降噪词、场景规则、Prompt）
├── macos/                 # macOS 原生 Swift + SwiftUI 实现
├── windows/               # Windows 原生 C# + .NET 8 WPF 实现（UI Automation + WH_KEYBOARD_LL + 托盘）
├── scripts/               # 词典清洗、双端图标生成（.icns + .ico）与打包脚本
└── .github/workflows/     # GitHub Actions 双端自动测试与成品打包流水线
```
