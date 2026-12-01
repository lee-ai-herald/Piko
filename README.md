<div align="center">
  <img
    src="docs/images/piko-icon.png"
    alt="Piko"
    width="128"
  >
  <h1>
    Piko
  </h1>
  <p>
    轻巧随手的 macOS 桌面悬浮工作台 —— 集任务规划板、番茄钟、剪贴板历史、富文本/Markdown 随笔与右上角迷你小窗于一体。
  </p>
  <p>
    <a href="https://github.com/lee-ai-herald/Piko/releases/latest">下载最新版本</a>
    ·
    小红书：<a href="https://xhslink.cn/o/5FpAxjYpHyH">Lee | Ai 吹号人</a>
  </p>
</div>

## 核心模块

* **规划板**：双向同步 Apple 提醒事项（支持按列表精细开关同步），支持周/月/年日程排期、当日时间轴拖拽、跨栏即时完成与撤回、已完成时间筛选
* **番茄钟**：专注与长短休息倒计时，支持绑定规划板任务、顶部菜单栏实时倒计时与今日专注统计
* **剪贴板**：自动记录文字与图片历史，支持搜索、收藏置顶与一键回填
* **随笔**：支持富文本快捷样式、所写即所见 Markdown 实时排版与图片粘贴/拖拽内联展示，选中文本可一键发送到规划板。大窗和小窗中都可将随笔卡片拖到另一张卡片的上方或下方，编辑和重启后保留顺序。拖入或拖出置顶区可调整置顶状态
* **右上角迷你小窗**：按 `⌃⌥M` 或点击顶栏按钮一键收拢至屏幕右上角，四模块无缝切换
* **应用内检查更新**：支持在「设置 › 数据与关于」中检测 GitHub Releases 新版本，并校验 SHA-256 后一键下载替换重启

## 默认全局快捷键

* `⌃⌥R`：规划板（打开或切至规划板，再按隐藏）
* `⌃⌥V`：剪贴板（打开或切至剪贴板，再按隐藏）
* `⌃⌥N`：随笔（打开或切至随笔，再按隐藏）
* `⌃⌥M`：大窗 / 小窗切换（在完整窗口与右上角迷你小窗间切换）

以上组合键均可在「设置 › 快捷键」中自由修改或关闭。

## 构建与打包

需要 macOS 13+ 与 Xcode Command Line Tools：

```bash
python3 scripts/build_app.py
```

构建脚本完全自包含（无需任何外部 `.app` 模板），构建产物位于 `build/Piko.app`。

运行 `scripts/tests/check_local_state.sh` 可用临时数据验证随笔排序、附件保存和多日排期。

## 权限说明

Piko 通过系统 [EKEventStore](https://developer.apple.com/documentation/eventkit/ekeventstore) 同步 Apple 提醒事项数据（支持 iCloud 同步）。首次使用时需在 *系统设置 > 隐私与安全性 > 提醒事项* 中授予权限。

## 致谢与协议

本项目最初基于 [reminders-menubar](https://github.com/DamascenoRafael/reminders-menubar) 二次演进，遵循 GNU General Public License v3 协议。

## License

This project is licensed under the terms of the GNU General Public License v3.0.  
See [LICENSE](LICENSE) for details.
