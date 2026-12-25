#!/usr/bin/env python3
"""Static KSU <-> SUSFS pin pairing check, both directions, in seconds.

The two pins must move together, and both have drifted independently before:

  direction 1  SUSFS -> KSU
      A new susfs4ksu kernel patch starts calling a ksu_*() helper that the
      pinned KSU tree does not have. Example: 3f0b811 added
      ksu_install_su_fd() and the link died ~18 min in (run 34444400054).

  direction 2  KSU -> kernel-side SUSFS
      A new SukiSU builtin commit calls a susfs_*() helper / uses a supercall
      command that only a newer susfs4ksu provides. Example: builtin@b5917072
      calls susfs_parse_priority_app_strings() and
      susfs_set_priority_uid_filter() and uses CMD_SUSFS_SET_PRIORITY_UID_FILTER,
      all added by susfs4ksu c05208e "susfs: Add priority uid filter" - with the
      previous 8224c73 pin the build dies ~9 min in, in
      drivers/kernelsu/{policy/allowlist,manager/pkg_observer,supercall/dispatch}.c.

  Both directions match code only: comments and string/char literals are
  stripped first. The 50_ patch also ships the build-time kallsyms hide list as
  string literals; those are data, not calls into the KSU tree (the 12/2026 KSU
  tree refactor renamed several of them, and matching the literals reported a
  false mismatch). Likewise a KSU comment naming a SUSFS hook (e.g.
  susfs_show_vfsmnt() in mount_hide.c) is not a call.

Run it after the SUSFS files are copied into the tree and the 50_ patch is
applied, i.e. from the kernel/common directory:

  check-susfs-pair.py --tree . --ksu drivers/kernelsu --susfs-patch <50_add.patch>

Exit code 0 = consistent, 1 = the pins drifted apart (prints every offender).
"""

import argparse
import pathlib
import re
import sys

KSU_CALL = re.compile(r'\b(ksu_[a-zA-Z0-9_]+)\s*\(')
SUSFS_CALL = re.compile(r'\b(susfs_[a-zA-Z0-9_]+)\s*\(')


def read_all(paths):
    out = []
    for p in paths:
        try:
            if p.is_file():
                out.append(p.read_text(errors='ignore'))
        except OSError:
            pass
    return '\n'.join(out)


def defines(text, sym):
    """Is `sym` defined (not just called) in this text?"""
    return re.search(r'\b' + re.escape(sym) + r'\s*\([^;{}]*\)\s*\n?\s*\{',
                     text) is not None


def strip_code(text):
    """Drop comments and string/char literals before matching code symbols."""
    text = re.sub(r'/\*.*?\*/', ' ', text, flags=re.S)
    text = re.sub(r'//[^\n]*', ' ', text)
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    text = re.sub(r"'(?:\\.|[^'\\])*'", "''", text)
    return text


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--tree', required=True,
                    help='kernel/common after the SUSFS copy + 50_ patch')
    ap.add_argument('--ksu', required=True,
                    help='KSU driver dir, e.g. drivers/kernelsu')
    ap.add_argument('--susfs-patch', required=True,
                    help='50_add_susfs_in_gki-android15-6.6.patch being applied')
    a = ap.parse_args()

    tree = pathlib.Path(a.tree)
    ksu_dir = pathlib.Path(a.ksu)
    ksu_code = strip_code(read_all(ksu_dir.rglob('*.c'))
                          + read_all(ksu_dir.rglob('*.h')))

    patch_txt = pathlib.Path(a.susfs_patch).read_text(errors='ignore')
    added = strip_code('\n'.join(l[1:] for l in patch_txt.split('\n')
                                 if l.startswith('+')
                                 and not l.startswith('+++')))

    # Kernel-side SUSFS as it exists in the tree right now.
    kernel_side = strip_code(
        read_all((tree / 'fs').glob('susfs*.c'))
        + read_all((tree / 'include/linux').glob('susfs*.h'))
        + read_all((tree / 'security/selinux').glob('*.c'))
    )

    bad = []

    # direction 1: SUSFS -> KSU
    ksu_calls = set(KSU_CALL.findall(added))
    for sym in sorted(ksu_calls):
        if defines(added, sym):
            continue
        if not re.search(r'\b' + re.escape(sym) + r'\b', ksu_code):
            bad.append(f'{sym}(): added by the susfs kernel patch, missing from '
                       f'the pinned KSU tree')

    # direction 2: KSU -> kernel-side SUSFS
    called = set(SUSFS_CALL.findall(ksu_code))
    for sym in sorted(called):
        if defines(kernel_side, sym) or defines(ksu_code, sym):
            continue
        bad.append(f'{sym}(): called by the KSU tree, not provided by the pinned '
                   f'susfs4ksu kernel side nor defined in the KSU tree')

    if bad:
        print('::error::KSU/SUSFS pin mismatch - the two pins must move together:')
        for b in bad:
            print('::error::  - ' + b)
        return 1

    print(f'KSU/SUSFS pairing OK: {len(ksu_calls)} ksu_*() calls in the patch, '
          f'{len(called)} susfs_*() calls in the KSU tree')
    return 0


if __name__ == '__main__':
    sys.exit(main())
