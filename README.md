# Subtle · 潜幕

**Subtle English subtitles as you type.**  
给日常中文打字配上一条润物细无声的双语电影字幕，原生支持 **Android 手机**、**macOS** 与 **Windows**。

不换输入法、不打卡、不做题——无论是在手机还是电脑上聊微信、飞书、写文档，屏幕上方/底部安静浮现地道英文，靠余光高频曝光自然记住单词和句型。

---

## 直接下载（无需登录 GitHub）

前往 **[Releases 页面](https://github.com/hachimi-zp/Subtle/releases/latest)** 下载对应平台安装包：
* **Android 手机版 (Android 8.0+)**：下载 **`Subtle-Android.apk`** 安装打开；按首页提示开启「悬浮窗」与「无障碍」两步开关（建议顺手点亮省电白名单并在多任务加锁），**无需更换手机输入法**，去微信正常聊中文即可在顶部看到双语字幕。
* **macOS (Apple Silicon / macOS 15+)**：下载 `Subtle-macOS-arm64.dmg`，把 **Subtle.app** 拖入「应用程序」打开；在系统设置 → 隐私与安全性 → 辅助功能中勾选 Subtle 即可全局生效。
* **Windows 10 / 11 (64位)**：下载 `Subtle-Windows-x64.zip`，解压后直接双击 **`Subtle.exe`** 即可使用（已内置完整运行库，关闭窗口自动缩小到右下角托盘）。

---

## 核心特性

* **零打扰电影字幕体验**：不换输入法、绝不抢焦点；手机端悬浮在微信顶部标题栏下方（不挡键盘、回桌面或锁屏自动收起），桌面端悬浮在屏幕底部；长段英文自动多行换行；默认常驻显示。
* **三端共享三层翻译引擎 + 轻上下文记忆**
  * **L1 本地词库 & 高频口头禅（< 5ms · 离线免费）**：内置 80,000+ 精洗中英词典与 130+ 组中文口头禅静默轮换，自动过滤超简单虚词防视觉疲劳。
  * **L2 免费基础整句层（开箱即用）**：macOS 优先支持系统原生 Apple 离线翻译；三端均内置免配置在线整句兜底与**中文口语/弹幕热词增强**。
  * **L3 AI 地道精翻（推荐 DeepSeek / 官方免费智谱 GLM-4-Flash）**：支持 DeepSeek、智谱 GLM-4-Flash、硅基流动、通义千问、Kimi、豆包、OpenAI、Gemini 等预设及一键直达官网拿 Key；自动携带**最近 2 句轻上下文**解决省略主语问题，并用暖金色单点高亮核心地道表达。
* **静默「顺手借用」**
  * **桌面端快捷键**：macOS `⌥⇧C` / Windows `Alt+Shift+C` 一键复制英文，`⌥⇧V` / `Alt+Shift+V` 直接粘贴上屏。
  * **手机端轻触复制**：默认手指 100% 穿透；也可在设置中开启「轻触顶部英文字幕即可复制」，一键粘贴进微信对话框。
* **高度可定制**：在独立「偏好设置」中自由调节**下方框体透明度（0%～100%，0% 为无框纯电影字幕）**、多款精选字体、字号、屏幕位置、停留时长或常驻显示。
* **默认隐私护盾**：自动跳过密码框、密码管理器（1Password / KeePass / 钥匙串）、支付宝/支付应用，以及手机号、银行卡、验证码、API Key。

---

## 本地源码构建

#### Android (JDK 17 + Gradle 8.7)
```bash
gradle -p android testDebugUnitTest
gradle -p android assembleRelease
# 输出安装包：android/app/build/outputs/apk/release/app-release.apk
```

#### macOS (Swift 6 / macOS 15+)
```bash
cd macos && swift run SubtleSelfTest
BUILD_DMG=1 ./scripts/build_mac_app.sh
open dist/Subtle.app
```

#### Windows (.NET 8 SDK / Windows 10 & 11)
```powershell
.\scripts\build_windows.ps1
```
