# Brim for Raycast

Install Brim and authorize its daemon first. In Raycast, run **Import Extension** and select this directory. For a CLI-only install set **Brim executable** to the absolute path returned by `command -v brim`. The default is the helper in /Applications/Brim.app. Run `npm ci`, `npm run check`, and `npm run build` with Node 22.22.2 or newer. Use `npm run dev` for local development.

| Command | Brim CLI |
| --- | --- |
| Battery Status | `brim status --json` |
| Set Charge Limit | `brim limit 80` |
| Top Up | `brim charge full` |
| Ready By | `brim ready-by 08:30 95` or `brim ready-by cancel` |

The extension passes arguments to the local executable without a shell. It never requests elevation. The daemon validates limits and targets.

在 Raycast 的 **Import Extension** 中选择此目录。请先安装 Brim 并授权守护进程。如单独安装了 CLI，请将扩展设置中的可执行文件路径改为 `command -v brim` 返回的绝对路径。支持查询状态、调整上限、单次充满和预约充电。预约使用本地时间，输入 `cancel` 可取消待启动的计划。
