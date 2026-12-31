# 星辰装扮素材

客户端从 `index.json` 读取商店，离线时使用内置样式。NAS 负责签到、余额、购买和佩戴。修改首发商品时，同步核对 NAS 的商品 ID、分类和星尘价格。

| 分类 | ID 前缀 | 可选素材要求 |
| --- | --- | --- |
| `avatarFrame` | `frame:` | 边长 256–512 px 的正方形，中心和四角透明 |
| `profileCard` | `card:` | 宽 480–1440 px，宽高比 2.5–4.5 |
| `chatBubble` | `bubble:` | 最长边 512 px |

## 新增装扮

在仓库根目录操作，使用 Python 3 和 Pillow。复制 `TEMPLATE/` 到独立的源目录，修改 `decoration.json`。ID 前缀后用 2–48 个小写字母、数字、下划线或连字符。价格为 0–100000 的整数，0 表示免费。稀有度可选 `classic`、`featured`、`limited`。

- `preview` 必填，宽 96–1024 px，高 32–1024 px。纯样式装扮可以删除 `asset` 字段。两种图片都使用源目录内的静态 PNG，每张最多 120 KiB。
- `style.gradient` 提供 1–5 个颜色，格式为 `#RRGGBB` 或 `#AARRGGBB`。深色模式通过 `style.dark` 覆盖对应字段。卡面和气泡的 `textColor` 与各渐变色在浅深模式下的对比度均需达到 4.5∶1。

```sh
# 在临时目录检查输出
python3 -B scripts/pack_decoration.py decorations/TEMPLATE --root "$(mktemp -d)"
# 对准备好的源目录生成素材并更新商店
python3 -B scripts/pack_decoration.py /path/to/source --update-index
```

脚本按内容摘要命名图片，输出到 `previews/` 和 `assets/`。加 `--update-index` 会按 ID 替换清单条目并移除旧图。提交时一起检查清单、图片和摘要。

## 维护首发清单

编辑 `tools/starter_catalog.py` 后，执行 `python3 -B decorations/tools/generate_starter.py` 重建首发素材。可加 `--only frame:sakura_petal` 只更新一项。单独使用 `--dart` 可打印 `client/lib/decorations/decoration_models.dart` 中的 `kBuiltInStarterDecorations` 常量。最后运行以下检查。

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest scripts/test_pack_theme.py scripts/test_pack_decoration.py
scripts/fast_check.sh test/theme_pack test/decorations
```
