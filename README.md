# vermeer-droidspaces-kernel

面向 **Redmi K70 (`vermeer`)** 的纯净 AOSP GKI `android13-5.15` 内核编译仓库：

- 默认使用官方同款 **`LTO=full`**（避免 Thin LTO 带来的手感差异），配置 16G Swap 防止 GitHub Actions 免费 runner OOM。
- 不夹带 ZRAM、网络增强、Re-Kernel 或内置 KSU hook，保持与官方 GKI 尽量一致；Root 建议通过 `init_boot` 使用 Magisk / APatch / KernelSU LKM。
- 仅打 Droidspaces 官方 kABI 槽位补丁并开启最小必需项 + `CONFIG_USER_NS=y` + kABI 安全可选项（IPv6 NAT / Macvlan）。
- AnyKernel3 脚本已固定 **`BLOCK=/dev/block/by-name/boot;`**，避免在 Android 13+ GKI v4 设备上误选 `init_boot`。
- 编译完成后同时上传 **Actions Artifacts** 并发布到 **GitHub Releases**，手机端可直接下载。

## 使用方式

1. 打开本仓库的 **Actions → Build K70 GKI 5.15 (Droidspaces + Full LTO) → Run workflow**。
2. 默认参数已按 Redmi K70 填好，直接点击运行（Full LTO 约需 35–60 分钟）。
3. 完成后前往 **Releases** 下载 `AnyKernel3-*-droidspaces-full.zip`（或裸 `Image`）。
4. **刷前务必备份原版 `boot.img`**，然后用 Horizon Kernel Flasher / FKM / Recovery 直接刷入 zip。

## 注意事项

- **不要开启 `CONFIG_CFS_BANDWIDTH` 或 `CONFIG_CGROUP_PIDS`**：这两个选项会破坏 5.15 GKI 的 kABI 且没有通用槽位补丁，未同步重编全套 `vendor_dlkm` 模块会直接无限重启。容器性能限制可直接使用 Droidspaces 的 **Pin to cores**。
- 若刷入后出现卡第一屏 / 无限重启，进 Fastboot 执行 `fastboot flash boot boot.img` 恢复，然后在 `Run workflow` 时更换 `kabi_slot_patch` 重编。
- 开机后建议检查厂商模块是否有符号不匹配：
  ```sh
  su -c "dmesg | grep -iE 'disagrees about version|Unknown symbol|failed to load'"
  ```
