# 版本冻结

外部组件的版本都钉死，改 pin 时同步改这里和 `.github/workflows/build.yml` 的 `env:`。

## 固定版本

| 组件 | 版本 / 提交 | 位置 |
|---|---|---|
| SukiSU Nova | `builtin` 分支 `c776d8abddc2`（3.0.1 线，UAPI 7） | CI `KSU_PIN` |
| SUSFS | `susfs4ksu` `gki-android15-6.6` @ `07b2a1449958`（v2.4.0） | CI `SUSFS_PIN` |
| KernelPatch | `bmax121/KernelPatch` @ `d4c88d667268` | CI `KP_PIN` |
| kpimg | `SukiSU-Nova/SukiSU_patch` @ `eec45788c9a1` | CI `KPIMG_COMMIT` / `KPIMG_SHA256` |
| AnyKernel3 | `Numbersf/AnyKernel3` | CI `AK3_PIN` |

## 怎么检出

CI 不调用 SukiSU 仓库里的 `setup.sh`，自己 clone + checkout：

```bash
git clone https://git.nya.shirkneko.top:20003/shirkneko/SukiSU.git ~/gki/KernelSU
git -C ~/gki/KernelSU checkout <KSU_PIN>
```

上游在 2026-12-21 的 v3.0.1 之后把 release、构建产物和管理器更新源都迁到自建 Forgejo
（`git.nya.shirkneko.top:20003/shirkneko/SukiSU`）。GitHub 镜像没同步到 3.0.1：它的
`builtin` 还停在 `4bec532`（3.0.0），当前 pin `c776d8ab` 只在 Forgejo 上，所以 clone 源
是 Forgejo。`SukiSU_patch` 的 kpimg 仍在 GitHub。

`setup.sh` 只额外做三件事——建 `drivers/kernelsu` 软链、往 `drivers/Makefile` 加
`obj-$(CONFIG_KSU) += kernelsu/`、往 `drivers/Kconfig` 加 `source "drivers/kernelsu/Kconfig"`，
CI 里照抄这三步并断言 `HEAD == KSU_PIN`。

不调用它的原因：`setup.sh` 的克隆源漂过三次（`ShirkNeko/` → `SukiSU-Ultra/` →
2026-11 起的第三方自建 Gitea `git.zako.shirkneko.top:20004/shirkneko/SukiSU`），
最后一次在 run 44980731191 直接把构建打红：那份 Gitea 历史里没有
`builtin@b16e899a`，`git checkout` 失败后落到 `|| echo "[-] Checkout default branch"`，
拿到没有 `KSU_SUSFS` 的默认分支，配对门禁报 10 个 `ksu_*()` 缺失。

## 版本线：Ultra 4.x → Nova 3.x

上游 2026-11-16 的 `c60f21b9`（"rename SukiSU-Ultra to SukiSU-Nova / Rebrand the
project and start a fresh 3.x version line"）不只是改名，版本号也重置了：

| | `VERSION_BASE` | `VERSION_TAG` |
|---|---|---|
| 旧 pin `b16e899a`（2026-10-30） | 40000 | 4.2.1 |
| 中间 pin `4bec532`（2026-11-16） | 30000 | 3.0.0 |
| 现 pin `c776d8ab`（2026-12-17） | 30000 | 3.0.1 |

`VERSION_BASE` 决定编进内核的 `KSU_VERSION`，管理器 APK 按它判断兼容性。所以内核和
APK 必须同一条版本线：**3.x 内核配 SukiSU Nova 的 APK，不能配 4.x 的 Ultra APK**。

UAPI 也随版本走：`4bec532`（3.0.0）是 UAPI 6，`c776d8ab`（3.0.1）是 UAPI 7。内核和管理器
要在同一条 UAPI 线上，升级内核时一起把管理器换到 Nova 3.0.1（包名 `com.sukisu.nova`）。

`builtin` 分支不是 `main` 的子分支，但它的 `Makefile` 也已经在 3.x 号段上，改名后从
`builtin` 取到的提交一律是 3.x。

## 升级到 Nova 时 SUSFS 也得跟着动

KSU 从 `b16e899a` 换到 `4bec532` 后，`kernel/selinux/sepolicy.c` 开始调用
`susfs_add_sus_type()` 和 `susfs_add_sus_avd_allowed_by_type()`，而旧的
`susfs4ksu@9311456` 两个都没有——本地跑配对门禁直接拒绝：

```
::error::  - susfs_add_sus_type(): called by the KSU tree, not provided by the pinned susfs4ksu kernel side
::error::  - susfs_add_sus_avd_allowed_by_type(): 同上
```

两个函数随 `8934afa`（"Refactor selinux_hide"）进入 susfs4ksu；`f98f082`（v2.4.0）
带着它们，`50_` patch 也多了 `security/selinux/ss/services.c`、`status.c` 两处 hook，
实测能干净 apply 到 6.6.143 树。

2026-12-25 从 `4bec532 + f98f082` 升到 `c776d8ab + 07b2a14`：

- KSU 侧 `builtin` 多出第 12 个开关 `KSU_SUSFS_INLINE_HOOK`（开 SUSFS 时唯一支持的
  hook 后端），UAPI 升到 7；
- SUSFS 侧跟着换到 `gki-android15-6.6` 的 2026-12-24 tip `07b2a14`（仍是 v2.4.0；
  v3.0.1 的发布说明写明匹配 v2.4.0 ABI）。12 月的 `50_` patch 改动（`58c8f25` 重构
  `KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS` 到构建期 `scripts/kallsyms.c`，`d7351e7` 更新
  ksu/susfs 符号表并带 selinux_hide 修复）是和新 KSU 重构配套的，`f98f082` 早于这些。

## 为什么不用 release tag

SukiSU 的 release 走 main 线，**不带 built-in SUSFS**：

```
v4.3.0             kernel/Kconfig 里 config KSU_SUSFS 的数量 = 0
v3.0.1             同上 = 0   (release 线仍不带 built-in SUSFS)
v4.2.1-r2          同上 = 0
builtin@b16e899a   同上 = 10   (4.x 线)
builtin@4bec532    同上 = 11   (3.x 线，多一个 PRIORITY_UID_FILTER)
builtin@c776d8ab   同上 = 12   (3.0.1 线，多一个 INLINE_HOOK)
```

而 `builtin` 分支没有任何 tag / release；v3.0.1 起 release 也只发在 Forgejo，GitHub
镜像没有新 tag。所以：

- 用 release tag：全部 `CONFIG_KSU_SUSFS*` 会被 kconfig 静默丢弃，构建「成功」但 SUSFS
  功能不存在；
- 用 `builtin` 的浮动 HEAD：会随上游漂移，曾出现 `kernel_umount_feature_set()` 被删但仍在
  `.set_handler` 里引用、构建 12 分钟后才报错的情况。

所以钉 `builtin` 的一个具体 commit，取 release 发布日当天的 builtin tip，并把配套的
susfs4ksu commit 一起钉死。

## 为什么这一对能配

两个方向都可能漂（`.github/scripts/check-susfs-pair.py` 的注释里记了例子）：

1. SUSFS → KSU：新 patch 调用 KSU 里没有的 `ksu_*()`，例如 `ksu_install_su_fd()`；
2. KSU → SUSFS：新 KSU 调用 SUSFS 里没有的 `susfs_*()` 或新 supercall，例如 `b5917072`
   要 `susfs_parse_priority_app_strings()`，配 `8224c73` 会链接失败。

当前这一对（`c776d8ab` + `07b2a14`）的状态：

- `builtin@c776d8ab` 真实调用的 37 个 `susfs_*()` 里，10 个由 KSU 自己的
  `kernel/selinux/selinux.c` 提供，其余 27 个都在 `07b2a14` 的 fs/susfs.c + 头文件里；
- 50_ patch 新增行里真实调用的 12 个 `ksu_*()` 全部存在于 KSU 树。

12/2026 的 KSU 树重构改掉了不少旧函数名。门禁原先直接扫 patch 全文，会把 kallsyms
隐藏名单里仍是字符串的旧符号名、以及 KSU 注释里提到的 `susfs_show_vfsmnt()` 误判成缺失；
现在先去掉注释和字符串再比对，两个方向仍各自检查。

静态门禁在复制 SUSFS 文件之后立刻跑，构建开始前就能失败。

## CI 断言

`Setup SukiSU Nova` 步骤在配对门禁之后检查：

- `KernelSU` 的 `HEAD` 等于 `KSU_PIN`；
- `/tmp/susfs4ksu` 的 `HEAD` 等于 `SUSFS_PIN`；
- `drivers/kernelsu/Kconfig` 里 `^config KSU_SUSFS` 恰好 12 项（防止有人把 pin 换成
  release 或 main）；
- 打印 KSU / SUSFS 的 commit、日期和 `SUSFS_VERSION`。

## 升级流程

1. 看 `builtin` 与 `susfs4ksu gki-android15-6.6` 的最新提交，取同一天的组合；
2. 本地先跑静态门禁（可以脱离内核树）：

   ```bash
   git clone --depth 1 -b builtin https://git.nya.shirkneko.top:20003/shirkneko/SukiSU.git /tmp/ksu
   git clone --depth 25 -b gki-android15-6.6 https://gitlab.com/simonpunk/susfs4ksu.git /tmp/susfs
   mkdir -p /tmp/t/{drivers,fs,include/linux}
   cp -r /tmp/ksu/kernel /tmp/t/drivers/kernelsu
   cp /tmp/susfs/kernel_patches/fs/* /tmp/t/fs/
   cp /tmp/susfs/kernel_patches/include/linux/* /tmp/t/include/linux/
   python3 .github/scripts/check-susfs-pair.py --tree /tmp/t \
     --ksu /tmp/t/drivers/kernelsu \
     --susfs-patch /tmp/susfs/kernel_patches/50_add_susfs_in_gki-android15-6.6.patch
   ```

3. 改 workflow 的 `KSU_PIN` / `SUSFS_PIN` 和本文表格，推上去看 CI；
4. CI 绿之后必须上机验证开机，这是唯一能证明「不是又一个无法开机的组合」的手段：
   从 CI 下载 `Image`，用 magiskboot 配上原 boot 的 ramdisk 重打，刷到 `boot_b`；
   开机后确认 `unknown symbol` 计数为 0、`/data/adb/ksu` 存在、`su` 可用，并确认管理器
   已换到 Nova 3.0.1（UAPI 7）；
5. 失败就回滚到上一组已知可开机的 pin（`4bec532` + `f98f082`，Nova 3.0.0 / UAPI 6，
   管理器一并换回 3.0.0；再往前是 `b16e899a` + `9311456`，4.x 线）再排查。

换版本线/UAPI（4.x ↔ 3.x、UAPI 6 ↔ 7）时还要同步换管理器 APK，见上文「版本线」。

## 2026-12-25 升级后的本地静态验证（CI/上机待做）

- `check-susfs-pair.py`（改为先去注释/字符串再比对）对 `c776d8ab + 07b2a14` 双向通过：
  patch 侧 12 个 `ksu_*()` 调用、KSU 侧 37 个 `susfs_*()` 调用；反向构造缺失符号
  （`susfs_init_bogus()` / `ksu_does_not_exist()`）时报错退出。
- 50_ patch 按 CI 顺序（先复制 SUSFS 文件再 `patch -p1`）干净应用，28 个目标文件无 hunk
  失败；`include/linux/susfs_def.h` 里 `KSU_OPTS=nohooks` 要替换的那行仍在。
- `drivers/kernelsu/Kconfig` 的 `^config KSU_SUSFS` = 12；在树副本上验证了
  `drivers/Makefile` / `drivers/Kconfig` 注入成功；`KSU_OPTS=inert` 的补丁在
  `core/boot.c` 上签名匹配、改完只剩一个 `static int __init kernelsu_init`。
- `verify-tree.sh` 通过。
- 完整 kleaf 构建与实机开机尚未做（下一步走 CI）。

## 已知可开机的组合

| KSU | SUSFS | 验证 |
|---|---|---|
| `b59170724cdc`（2026-10-27） | `0606e19afae9`（2026-10-27） | run 41182178821 构建，刷 boot_b 开机，583 模块 / unknown=0 / KSU 4.3.0 root |
| `b16e899a555e`（2026-10-30） | `93114563fd6b`（2026-10-29） | run 41193522848 双变体绿，刷 boot_b 开机，583 模块 / unknown=0 / SUSFS 生效（4.x 线） |
| `4bec532dd447`（2026-11-16） | `f98f08223bbf`（2026-11-15） | run 45326274881 双变体绿，刷 boot_a 开机，2026-11-24 验收见下（Nova 3.x 线） |

### `4bec532` + `f98f082` 的上机验收（2026-11-24）

刷的是 ksu 变体的 `Image`（sha256 `2aa09aa8…`），落在 `boot_a`，活动槽 `_a`。

```
Kernel Version: 30007        (ksud debug version → 3.x 线)
uapi_version: 6              (与 Nova APK 一致)
runtime_mode: built-in, lkm: false
SUSFS: v2.4.0, implementation builtin
SUSFS features: 10 项，含 CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER
KPM: extension check → supported
管理器: com.sukisu.nova 已认证
su: uid=0 context=u:r:ksu:s0，Seccomp 0 / Seccomp_filters 0
模块: lsmod 584 行，dmesg unknown symbol = 0
```

`boot_a` 分区里的 kernel 与 CI 产物 Image 逐字节相同，说明跑的就是 CI 编的那份。
回滚槽 `boot_b` 还是 6.6.118 + SUSFS v2.3.0（`com.sukisu.ultra`），切回去要同步换回
Ultra 4.x 的 APK，否则管理器对不上、表现为没有 root。

已知现象（不是这次引入的）：启动期 dmesg 有 3 条
`WARNING at kernel/seccomp.c:576 seccomp_filter_release`，调用链是
`ksu_handle_setresuid → seccomp_filter_release`。原因是 KSU 按
`LINUX_VERSION_CODE >= 6.11` 才设 `PF_EXITING`，而 6.6.143 这个 ACK 已经 backport 了
6.11 的 `WARN_ON((tsk->flags & PF_EXITING) == 0)` 检查，于是走 `#elif >= 5.11` 分支只设了
`sighand`、WARN 后直接 return。影响是旧 filter 的引用计数没被 put（每次一个，量级很小）
并打印一份寄存器 dump；seccomp 本身已经靠 `current->seccomp.filter = NULL` 解除，
实测 `su -c` 的 `Seccomp: 0`，功能不受影响。4.x 的 `app_profile.c` 这段与 3.x 逐字节相同，
所以老内核同样会有这几条。

susfs4ksu 12-18 的 `5391c3b` 把同类修复放在 `10_enable_susfs_for_ksu.patch`（给官方
KernelSU 用的集成补丁）里；本仓库的 builtin 自带 SUSFS 集成，不打那个 patch，所以升级后
是否消失要在上机验证时看 dmesg。

`b5917072` 之后上游把 `allowlist.c` 的 `fall through` 注释改成了带版本判断的写法，我们的
sed 重写对新 pin 无害，等确认稳定后可以删掉。

## 回滚

上一组（`4bec532` + `f98f082`，Nova 3.0.0 / UAPI 6）的 boot 镜像还在本地，切回它时把
管理器也换回 Nova 3.0.0；`boot_b`（6.6.118 + SUSFS 2.3.0）是 4.x 线的远一层退路：

```bash
fastboot flash boot_b <上一组的 boot 镜像>
```
