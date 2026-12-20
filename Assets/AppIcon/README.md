# UUFlow R4 I1

自有品牌图形按本项目许可使用。AppIcon-1024.png 与 I1-host.svg 为主机原稿，AppIcon.icns 由 PNG 导出。菜单栏使用 I1-light.svg 作为 20 点单色模板，浅深色由系统处理。控制端使用镜像版本。操作图标沿用 SF Symbols。

重新生成 icns（`scripts/uuflow app` 只拷 icns，不从 PNG 生成）：

```bash
mkdir AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s AppIcon-1024.png --out AppIcon.iconset/icon_${s}x${s}.png
  sips -z $((s*2)) $((s*2)) AppIcon-1024.png --out AppIcon.iconset/icon_${s}x${s}@2x.png
done
iconutil -c icns AppIcon.iconset -o AppIcon.icns && rm -r AppIcon.iconset
```
