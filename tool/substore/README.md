# Sub-Store 随包产物

本目录是 **Sub-Store 上游发布的未修改构建产物**，由 Meridian 随 Windows 安装包
分发（`scripts/package_windows.sh --with-substore`）。Meridian 不修改、不链接
这些文件，仅以独立 Node 进程方式托管。

## 来源

| 文件 / 目录 | 上游仓库 | 版本 | 许可证 |
| --- | --- | --- | --- |
| `substore.js` | <https://github.com/sub-store-org/Sub-Store> | 2.44.35（`VERSION`），tag `2.44.35`，commit `08b272c55d857dd8cfbb26ffb726c236c74b4c0b` | AGPL-3.0，见 [LICENSE](LICENSE) |
| `frontend/` | <https://github.com/sub-store-org/Sub-Store-Front-End> | 2.34.6（`FRONTEND_VERSION`） | GPL-3.0，见 [frontend/LICENSE](frontend/LICENSE) |

## 许可证提示

`substore.js` 为 **AGPL-3.0**，与 Meridian 主体的 GPL-3.0-or-later 不同。
再分发含本目录的安装包时，AGPL-3.0 第 13 条随之适用（网络服务须向用户提供
对应源码）。上游源码见上表地址。详见仓库根目录 [NOTICE](../../NOTICE)。

## 更新方式

上游发布新版本后，从上述仓库取对应 tag 的构建产物替换，并同步更新
`VERSION` / `FRONTEND_VERSION` 与本文件的 commit 记录。

## 不入库的运行时文件

- `node.exe` —— 体积约 100 MB，打包时从本机 Node 安装或 `NODE_EXE` 拷贝（见 `.gitignore`）
- `ssdata/` —— Sub-Store 运行时数据目录，含用户订阅与 token（见 `.gitignore`）
