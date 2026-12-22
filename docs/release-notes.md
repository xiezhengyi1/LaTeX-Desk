## 本次更新

- macOS 从 Finder 打开 TeX 文件时，每份稿件都有独立窗口。可以一次打开多份，窗口只显示文件名，保留大纲、搜索和相对路径编译。按 ⌘O 仍可打开完整项目。
- macOS 和 Windows 的源码编辑器新增行操作快捷键。按 ⌘/ 或 Ctrl+/ 可切换当前行或选中多行的注释。
- 调整了工具栏、标签、分栏边界和深浅色主题的显示效果。

## 选择下载包

- **Windows x64 预览版**　下载 Windows-x64.zip，完整解压后运行 LaTeX Desk.exe。无需安装，尚未进行代码签名。
- **macOS 14 及以上，Apple Silicon**　下载 macOS-arm64.dmg，打开后拖入「应用程序」。应用使用本地签名，未经过 Apple 公证。

## 轻量版与离线编译

已下载的 v33 资源包可继续使用。

- 两端都内置 Tectonic 0.17.0，按需下载并缓存字体和宏包。首次编译需要联网，初始化可能需要几分钟。
- 需要完整离线资源时，macOS 打开「设置 → 编译」，Windows 点击右上角「设置」，选择「下载完整离线资源包」。支持查看进度、取消和移除。下载后自动校验 SHA-256，下一次编译直接使用。
- texlive-v33.zip 是两端共用的可选资源包（约 1.5 GB）。正常安装只需下载对应平台的应用。通过系统名称指定的字体须在本机安装。
- 可用 SHA256SUMS.txt 核对下载文件。

## Windows 预览范围

支持打开项目、源码高亮和行号、章节导航、Ctrl+S 保存编译、PDF 预览与导出、SVG 绘图和 Markdown 编辑。Windows 版尚未提供文献库、PDF 批注、SyncTeX 双向定位、翻译、自动关联插图编译及 Markdown 文档导出。详见 [Windows 使用说明](https://github.com/xiezhengyi1/LaTeX-Desk/blob/v0.5.62/Windows/README.md)。
