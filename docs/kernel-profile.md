# Where the kernel's time goes

How to profile the translated kernel per C function inside cs-linux, what the profiles of
the common workloads show, and which functions earned a C# override
([`overrides/`](../overrides/cs-overrides.json)).

## How to profile

The kernel's functions are C# methods named after the wasm name section
(`LinuxWasm2Cs_Kernel_F_46__F7495_crc32c`), so a sampling profile of a NativeAOT `cslinux`
gives kernel C functions directly.

```sh
dotnet publish src/CsLinux.Cli -c Release -r linux-x64 -p:StripSymbols=false -o /tmp/cli   # in cs-linux
perf record -F 1999 -e cpu-clock -o run.data -- /tmp/cli/cslinux <args>
perf script -i run.data -F comm,tid,ip,sym,dso > run.txt
scripts/kernel-profile.py run.txt 30
```

[`scripts/kernel-profile.py`](../scripts/kernel-profile.py) splits the samples by layer (kernel
C, kwemu, code `--jit=block` translated, cslinux, .NET runtime and libc, host kernel) and lists
the top kernel C functions. `perf_event_paranoid` 2 is enough (`cpu-clock` on one's own
process). The guest's `memory.copy` and `memory.fill` (the kernel's `memcpy` and `memset`) are
already host `memmove` and `memset`, under runtime/libc.

## Profiles (Dec 20, 2026)

LinuxWasm2Cs 0.20.0 (wasm64 kernel), cs-linux main 937f00a, `--jit=block`, NativeAOT,
linux-x64 cloud VM (4 cores). Shares are of all samples of the process.

| Workload | kernel C | kwemu | translated | cslinux | runtime/libc | host kernel | Top kernel C functions |
|---|---:|---:|---:|---:|---:|---:|---|
| fork+exec `/bin/true` x2000 | 27.6% | 8.4% | 24.7% | 13.7% | 14.6% | 10.9% | kernel_clone 2.9%, __zap_vma_range 1.4%, kw_flush_tlb_range 0.9%, handle_mm_fault 0.8% |
| `--cpus 4`, 4 fork loops + shell loop | 12.1% | 6.0% | 47.5% | 4.7% | 18.6% | 11.1% | next_uptodate_folio 0.5%, __zap_vma_range 0.4%, copy_process 0.4%, _raw_spin_lock 0.3% |
| ext4 volume: 3000 files, 128 MiB, copies, sync | 34.7% | 5.1% | 8.4% | 4.1% | 8.1% | 39.5% | **crc32c 7.7%** (22% of kernel C), __ext4_check_dir_entry 1.4%, lookup_fast 1.0% |
| OCI alpine (EROFS): `find /` x20, `cat` x300 | 21.8% | 19.4% | 15.4% | 11.4% | 10.8% | 21.1% | kernel_clone 1.1%, lookup_fast 1.0%, kw_user_addr 0.7% |
| SDK 11: `dotnet new console`, build, run | 2.1% | 0.8% | 64.6% | 15.5% | 12.3% | 4.7% | user_mode_loop 0.1%, kw_set_pgd 0.05% |
| `-p` TCP: 8 x 64 MiB + 200 small | 15.8% | 2.2% | 7.1% | 14.1% | 43.0% | 17.8% | cpu_startup_entry 1.3% (idle), filemap_get_entry 0.4%, tcp_sendmsg_locked 0.3% |

Apart from `crc32c` the kernel's time is flat: no function above 3% of the process, and the
top ones (`kernel_clone`, `__zap_vma_range`, page-table and maple-tree walks) are not leaf
helpers an override could replace with an intrinsic. In the .NET SDK workload the kernel is
2% of the time: its speed is the guest CPU's (cs-linux's `--jit=block`), not the kernel's.

## Overrides

| Function | Why | Bodies | Effect |
|---|---|---|---|
| `__multi3` | shift-and-add 128-bit multiply on every scheduler pick | `any`: `Math.BigMul` | |
| `crc32c` | ext4 and jbd2 metadata checksums (inodes, directory blocks, bitmaps, journal) on every write and read; the generic slice-by-8 tables | `sse42` (x64 CRC32), `crc32` (arm64 CRC32C); the translated body elsewhere | ext4 workload above: crc32c 161 -> 28 samples, wall -9% (0.89 -> 0.79 s, median of 5); 12000 small files -13% (1.00 -> 0.89 s); fork loop unchanged |

`OverrideTests` checks each body against a bitwise CRC-32C and that reference against the
translated `crc32c` on the kernel's own tables, on x64 and arm64 (CI job `test-arm64`).
