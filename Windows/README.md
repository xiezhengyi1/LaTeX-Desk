# LaTeX Desk for Windows x64 · 预览版

将整个 ZIP 解压到本机可写的短路径，例如文档目录下的 Desk。打开「LaTeX Desk」目录里的 LaTeX Desk.exe，保留同目录的 resources、locales、DLL 和许可文件。首次启动时，未签名的应用可能出现 Windows 安全提示。请从项目的 GitHub Release 下载，并使用 Get-FileHash 核对 SHA256SUMS.txt 中的摘要。

- 在设置（Ctrl+,）中预览并选择跟随系统、浅色或深色。右上角的半圆按钮可以直接切换浅色和深色。
- Ctrl+O 打开项目目录，Ctrl+Alt+O 打开文件。支持 UTF-8 文本。点击左侧文件可切换标签，点击标题可跳转。
- Ctrl+S 保存打开的修改并编译最近选中的 TeX 主稿。独立文稿请包含 documentclass，子文件可在第一行写入 % !TeX root = ../main.tex。Ctrl+Enter 编译或停止。点击底部消息查看日志。
- 在 TeX 源码中用 Ctrl+/ 切换注释，Ctrl+G 跳转到行或列，F8 和 Shift+F8 切换诊断。Ctrl+Shift+O 在 TeX 源码中插入有序列表。工具栏「⋯」列出更多操作。
- PDF 预览支持文字选择、适宽、缩放和导出。点击「阅读」可展开预览。拖动中间分隔线可调整宽度。
- 选 SVG 使用图形库与属性面板。箭头两端独立调节，图形库保存在本机用户目录中。Markdown 支持富文本、源码和并排编辑。

本版内置 Tectonic 0.17.0。首次编译联网按需下载字体与宏包，以后复用本机缓存。右上角「设置」（Ctrl+,）可下载、取消或移除完整离线资源包。项目中使用的系统字体需要在 Windows 上安装。尚未移植 macOS 的文献库、PDF 批注、SyncTeX 双向定位、自动关联插图编译、Markdown 文档导出和翻译服务。SVG 导出 PDF 使用栅格图。

## 从源码运行

使用 Node.js 24，在 Windows 子目录执行 `npm ci`。设置 TECTONIC_BIN 指向 Tectonic 可执行文件，TEX_BUNDLE 可指定本地 TeX ZIP。运行 `npm start` 启动，`npm run smoke` 用临时项目测试编译、预览和编辑。回到仓库根目录使用 PowerShell 7 运行 `./scripts/package-windows.ps1` 生成轻量版 Windows x64 ZIP，需要 curl 和 7-Zip。
