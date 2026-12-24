#!/usr/bin/env bash
# verify-tree.sh <kernel tree>
#
# 我方的内核 delta（trusty-rescue + pid 钳制 + DroidSpaces kABI）现在**烘在树里**
# 而不是构建时打补丁（2026-10-30 起，见 `git log 537ebbfb..`）。所以这一步不做任何
# 修改，只做源码级门禁：任何一条改动丢了（错误合并、误 revert、上游 tag 误覆盖）
# 立刻失败，而不是 20 分钟后编出一个静默功能不全的内核。
#
# 二进制层的门禁在 workflow 的 version gate：CONFIG_TRUSTY_RESCUE / nvhe cmdline /
# 13 个 __ksymtab_* 导出 / verify-os4-kcfi.py 的 KCFI 哈希逐位比对。
set -euo pipefail

TREE=${1:?usage: $0 <kernel tree>}
fail() { echo "::error::in-tree dash delta broken: $*"; exit 1; }

[ -d "$TREE" ] || fail "no such tree: $TREE"

# ------------------------------------------------ 版本三处必须一致
# 树里的 SUBLEVEL、CI 的版本门禁正则、workflow 里那条 SUBLEVEL gate 是三个独立的
# 手写数字。升 ACK 基底时漏改任何一处，要么编译前就 fail，要么编完了才在版本门禁
# 崩（run 44005590705：内核明明是 6.6.143，门禁正则还写着 118，白烧 17 分钟）。
SUB=$(sed -n 's/^SUBLEVEL[[:space:]]*=[[:space:]]*\([0-9]\+\).*/\1/p' "$TREE/Makefile" | head -n1)
[ -n "$SUB" ] || fail "cannot read SUBLEVEL from $TREE/Makefile"
WF="$TREE/.github/workflows/build.yml"
if [ -f "$WF" ]; then
  # build.yml 里的门禁是 grep -Eq "^Linux version 6\.6\.NNN.*-lakitu"，用 -F 按字面匹配
  grep -qF "Linux version 6\\.6\\.${SUB}" "$WF" \
    || fail "CI version gate does not match SUBLEVEL=$SUB (see the Version gate step in .github/workflows/build.yml)"
  grep -qF "SUBLEVEL[[:space:]]*=[[:space:]]*${SUB}" "$WF" \
    || fail "CI SUBLEVEL gate does not match SUBLEVEL=$SUB"
  # 反过来也要拦：门禁里不该再出现其它 6.6.NNN（改漏一半的典型症状）
  other=$(sed -n 's/.*Linux version 6\\\.6\\\.\([0-9]\+\).*/\1/p' "$WF" | sort -u | grep -vx "${SUB}" | head -n1 || true)
  [ -z "$other" ] || fail "CI version gate still carries a stale kernel version: 6.6.$other (tree is 6.6.$SUB)"
fi

# ------------------------------------------------ trusty-rescue
[ -f "$TREE/drivers/trusty_rescue/trusty_rescue.c" ] || fail "drivers/trusty_rescue/trusty_rescue.c missing"
grep -q 'trusty_rescue/Kconfig' "$TREE/drivers/Kconfig" || fail "drivers/Kconfig not hooked"
grep -q 'trusty_rescue/' "$TREE/drivers/Makefile" || fail "drivers/Makefile not hooked"
# 我们的配置全在单独的 fragment 里（gki_defconfig 必须保持上游原样）
DEF="$TREE/arch/arm64/configs/gki_defconfig"
FRAG="$TREE/arch/arm64/configs/dash_gki.fragment"
[ -f "$FRAG" ] || fail "arch/arm64/configs/dash_gki.fragment missing"
grep -q 'dash_gki.fragment' "$TREE/BUILD.bazel" \
  || fail "defconfig_fragments does not wire dash_gki.fragment into BUILD.bazel"
grep -q 'CONFIG_TRUSTY_RESCUE=y' "$FRAG" || fail "CONFIG_TRUSTY_RESCUE=y missing from dash_gki.fragment"
grep -q 'kvm-arm.mode=nvhe' "$FRAG" || fail "fragment cmdline is not kvm-arm.mode=nvhe"
grep -q 'kvm-arm.mode=protected' "$FRAG" && fail "fragment cmdline flipped back to kvm-arm.mode=protected"
grep -qE '^CONFIG_(SYSVIPC|TRUSTY_RESCUE)=y|^# CONFIG_MODULE_SIG_PROTECT' "$DEF" \
  && fail "our config leaked back into gki_defconfig (keep it pristine, use the fragment)"

# ------------------------------------------------ OS4 vendor hooks (13)
HOOKS="android_vh_remove_mapping
android_vh_remove_mapping_failed
android_vh_filemap_get_folio_end
android_vh_put_super
android_vh_fuse_request_end_ext
android_vh_fuse_request_fetch
android_vh_mmap_lock_free
android_vh_mmap_lock_init
android_vh_percpu_rwsem_init
android_vh_rcu_boost_end
android_vh_rcu_boost_start
android_vh_sync_rcu_wait_end
android_vh_sync_rcu_wait_start"

# 2026-11（ACK 6.6.143 同步）起，这 13 个 hook 已由 ACK 自己收进树
# （vmscan.h / mm.h / fs.h / fuse.h / sched.h / dtask.h / rcu.h），本地不再有
# dash_os4_stub.h。门禁改成三条：ACK 头里定义还在、调用点还在、export 分工没变
# （11 个在 vendor_hooks.c，mmap_lock_init/_free 在只声明的 TU 里）。
for h in $HOOKS; do
  grep -rq "DECLARE_HOOK($h," "$TREE/include/trace/hooks/" \
    || fail "DECLARE_HOOK($h) missing from the ACK hook headers"
  grep -q "EXPORT_TRACEPOINT_SYMBOL_GPL($h);" \
      "$TREE/drivers/android/vendor_hooks.c" \
      "$TREE/drivers/android/dash_os4_decl_exports.c" 2>/dev/null \
    || fail "export of $h missing"
  grep -qr "trace_${h}(" "$TREE/mm" "$TREE/fs" "$TREE/kernel" \
    || fail "call site of $h missing (hook would never fire)"
done

[ -f "$TREE/drivers/android/dash_os4_decl_exports.c" ] \
  || fail "drivers/android/dash_os4_decl_exports.c (declaration-only CRC TU) missing"
grep -q 'dash_os4_decl_exports.o' "$TREE/drivers/android/Makefile" \
  || fail "declaration-only CRC TU not wired into drivers/android/Makefile"
# mmap_lock_init/_free 只能从只声明的 TU 导出：genksyms 只有在 EXPORT 所在 TU
# 没见过 DEFINE_TRACE_FN 定义时才算出 stock 的 CRC（见 docs/in-tree-deltas.md）。
for h in android_vh_mmap_lock_init android_vh_mmap_lock_free; do
  grep -q "EXPORT_TRACEPOINT_SYMBOL_GPL($h);" \
      "$TREE/drivers/android/dash_os4_decl_exports.c" \
    || fail "$h must be exported from dash_os4_decl_exports.c"
  # vendor_hooks.c 与 kernel/sched/vendor_hooks.c 都是 CREATE_TRACE_POINTS 的 TU，
  # 从那里导出会算出 stock 之外的 CRC（os_cpu_qi.ko 拒载）。
  # kernel/sched/vendor_hooks.c 的两条是 ACK 2026-10 自己加的，我们删掉了。
  for t in drivers/android/vendor_hooks.c kernel/sched/vendor_hooks.c; do
    grep -q "EXPORT_TRACEPOINT_SYMBOL_GPL($h);" "$TREE/$t" \
      && fail "$h must NOT be exported from $t (CREATE_TRACE_POINTS TU -> stock CRC mismatch)"
  done
done
# 同一个 hook 只能在一个 TU 里导出一次（ACK + 小米树都加过的符号会出现两条）
dup=$(grep -h '^EXPORT_TRACEPOINT_SYMBOL_GPL(' "$TREE/drivers/android/vendor_hooks.c" \
        "$TREE/drivers/android/dash_os4_decl_exports.c" \
      | sort | uniq -d)
[ -z "$dup" ] || fail "duplicate EXPORT_TRACEPOINT_SYMBOL_GPL in drivers/android: $dup"

[ -f "$TREE/android/abi_gki_aarch64_dash_os4" ] || fail "android/abi_gki_aarch64_dash_os4 (KMI whitelist) missing"
grep -q 'abi_gki_aarch64_dash_os4' "$TREE/BUILD.bazel" || fail "KMI whitelist not wired into BUILD.bazel"
KMI="$TREE/android/abi_gki_aarch64_dash_os4"
# 白名单就是 CONFIG_TRIM_UNUSED_KSYMS 的 keep 表：漏一条，镜像里就没有这条导出。
for sym in LZ4_compress_default find_user free_uid; do
  grep -q "^  ${sym}\$" "$KMI" || fail "$sym not whitelisted (TRIM would drop its export)"
done
# 13 个 hook 的 __tracepoint_* + 最后一个 futex 的 tracepoint，外加对应的 __traceiter_*
grep -q '^  __tracepoint_android_vh_futex_wait_queue_start$' "$KMI" \
  || fail "android_vh_futex_wait_queue_start not whitelisted (os_cpu_qi.ko would fail to load)"

# ------------------------------------------------ DroidSpaces: kABI padding + configs
# SYSVIPC 会改 task_struct 布局，所以字段挪进了 ANDROID_KABI_RESERVE(6..8)，
# 让 stock（无 SYSVIPC）与我们的布局逐字节一致。
grep -q 'ANDROID_KABI_USE(6, struct sysv_sem sysvsem)' "$TREE/include/linux/sched.h" \
  || fail "DroidSpaces SYSVIPC kABI padding missing from include/linux/sched.h"
for sym in SYSVIPC POSIX_MQUEUE IPC_NS PID_NS DEVTMPFS USER_NS \
           TMPFS_XATTR TMPFS_POSIX_ACL NETFILTER_XT_MATCH_ADDRTYPE IP_SET \
           NETFILTER_XT_SET MACVLAN IP6_NF_NAT \
           IP6_NF_TARGET_MASQUERADE KPROBES KALLSYMS KALLSYMS_ALL; do
  grep -q "^CONFIG_${sym}=y$" "$FRAG" || fail "dash_gki.fragment lost CONFIG_${sym}=y"
done
# CPU bandwidth provisioning resizes struct cfs_rq -> struct rq, and the pids
# controller resizes struct css_set::subsys[] -> task_struct; either one rewrites
# genksyms CRCs that MTK's prebuilt sched modules were built against. Both stay
# out of the fragment (see the fragment comment for the measured numbers).
grep -q '^CONFIG_CFS_BANDWIDTH=y$' "$FRAG" \
  && fail "CONFIG_CFS_BANDWIDTH must stay off (struct rq CRC / vendor module refusal)"
grep -q '^CONFIG_CGROUP_PIDS=y$' "$FRAG" \
  && fail "CONFIG_CGROUP_PIDS must stay off (css_set array size / task_struct CRC)"
grep -q '^# CONFIG_MODULE_SIG_PROTECT is not set$' "$FRAG" \
  || fail "MODULE_SIG_PROTECT must stay off (system_dlkm protected-symbol refusal)"
# ------------------------------------------------ pid clamp
grep -qE '^#define PID_MAX_LIMIT[[:space:]]+PID_MAX_DEFAULT' "$TREE/include/linux/threads.h" \
  || fail "PID_MAX_LIMIT is not clamped to PID_MAX_DEFAULT in include/linux/threads.h"
grep -q 'pid_max_max = PID_MAX_DEFAULT' "$TREE/kernel/pid.c" \
  || fail "pid_max_max hard clamp missing from kernel/pid.c"

# ------------------------------------------------ capability check (factory-build residue)
# dash-w-oss 清理 CONFIG_FACTORY_BUILD 时把 commoncap.c 的 #ifdef/#else 一起删掉，
# 留下无条件 return 0：同 user_ns 的 capability 检查全部放行，capable() 恒真，
# capable_wrt_inode_uidgid -> ns_capable 同样受影响。基底同步会被带回来，这里钉死。
grep -q 'return cap_raised(cred->cap_effective, cap) ? 0 : -EPERM;' \
    "$TREE/security/commoncap.c" \
  || fail "cap_capable() must use cap_raised(cred->cap_effective, cap) (unconditional return 0 from the Xiaomi base is back)"

echo "in-tree dash delta verified:"
echo "  trusty-rescue      driver + Kconfig/Makefile hook + nvhe cmdline + CONFIG_TRUSTY_RESCUE=y"
echo "  DroidSpaces        SYSVIPC kABI padding in sched.h + dash_gki.fragment (SYSVIPC/IPC_NS/PID_NS/DEVTMPFS/MACVLAN/NAT66/..., MODULE_SIG_PROTECT off, CFS_BANDWIDTH/CGROUP_PIDS off), gki_defconfig untouched"
echo "  os4-vendor-hooks   13 tracehooks from the ACK tree, all called, export split kept (11 + 2), KMI list wired (13 hooks + LZ4 + find_user/free_uid/futex)"
echo "  pid-max-clamp      pid space clamped to 32768"
echo "  capability         cap_capable() uses cap_raised (no factory-build return 0)"
echo "  (binary gates still to run after the build: CONFIG checks, __ksymtab_*, KCFI hashes)"
