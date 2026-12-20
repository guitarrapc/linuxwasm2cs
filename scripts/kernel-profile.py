#!/usr/bin/env python3
"""Splits a perf profile of a NativeAOT cslinux by layer and by kernel C function.

  perf record -F 1999 -e cpu-clock -o run.data -- cslinux <args>
  perf script -i run.data -F comm,tid,ip,sym,dso > run.txt
  kernel-profile.py run.txt [TOP]

cslinux must be published with symbols (dotnet publish -p:StripSymbols=false). The kernel's
functions are methods named after the wasm name section (..._Kernel_F_46__F7495_crc32c), so a
sample in one is a sample in that kernel C function (or in what ILC inlined into it). Layers:
kernelC (the kernel's own C), kwemu (kw_run and kwemu's a64_* code: the guest CPU interpreter),
translated (code cslinux's --jit=block wrote: no symbol), cslinux (its managed code),
runtime/libc (the .NET runtime, GC, libc: memory.copy and memory.fill land here),
host-kernel (the host's kernel: I/O, page faults, futexes).
See docs/kernel-profile.md.
"""
import collections
import re
import sys

LINE = re.compile(r'\s*(\S+)\s+(\d+)\s+([0-9a-f]+)\s+(.*)\((.*)\)\s*$')
KERNEL_FN = re.compile(r'LinuxWasm2Cs_(?:Smp_)?LinuxWasm2Cs_Kernel(?:Smp)?_F_\d+__F\d+_(.+)$')
KWEMU = ('kw_run', 'a64_', '_La64_', '_Lemu_')


def main():
    top = int(sys.argv[2]) if len(sys.argv) > 2 else 30
    layer = collections.Counter()
    fn = collections.Counter()
    total = 0
    for line in open(sys.argv[1], errors='replace'):
        m = LINE.match(line)
        if not m:
            continue
        sym, dso = m.group(4).strip(), m.group(5)
        total += 1
        if dso == '[kernel.kallsyms]':
            layer['host-kernel'] += 1
            continue
        k = KERNEL_FN.match(sym)
        if k:
            name = k.group(1)
            c = 'kwemu' if name.startswith(KWEMU) else 'kernelC'
            fn[(c, name)] += 1
        elif not sym or sym.startswith('[unknown]'):
            c = 'translated'
        elif sym.startswith('LinuxWasm2Cs_'):
            c = 'kernel-other'
        elif sym.startswith('CsLinux'):
            c = 'cslinux'
            fn[(c, sym)] += 1
        else:
            c = 'runtime/libc'
            fn[(c, sym)] += 1
        layer[c] += 1
    if total == 0:
        sys.exit('kernel-profile: no samples (was perf script run with -F comm,tid,ip,sym,dso?)')
    print(f'{total} samples')
    for c, n in layer.most_common():
        print(f'  {c:14s} {100 * n / total:6.2f}%')
    kc = max(layer['kernelC'], 1)
    print(f'\ntop {top} kernel C functions: % of all samples, % of kernel C')
    for (c, name), n in [x for x in fn.most_common() if x[0][0] == 'kernelC'][:top]:
        print(f'  {name:40s} {100 * n / total:6.2f}% {100 * n / kc:6.2f}%')
    print('\ntop 15 outside kernel C')
    for (c, name), n in [x for x in fn.most_common() if x[0][0] != 'kernelC'][:15]:
        print(f'  {c:12s} {name[:80]:80s} {100 * n / total:6.2f}%')


if __name__ == '__main__':
    main()
