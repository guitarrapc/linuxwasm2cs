// __multi3(ret, a_lo, a_hi, b_lo, b_hi): the low 128 bits of a * b, stored at ret.
// unkernel's build implements it as a shift-and-add loop of up to 64 iterations, and the
// scheduler (EEVDF's entity_eligible, pick_next_entity) calls it on every pick.
ulong p = (uint)l0; // the kernel keeps 64-bit pointers into its 32-bit memory
if (p > size || size - p < 16) goto ovr_oob;
ulong hi = Math.BigMul((ulong)l1, (ulong)l3, out ulong lo);
hi += (ulong)l1 * (ulong)l4 + (ulong)l2 * (ulong)l3;
*(ulong*)(mem + p) = lo;
*(ulong*)(mem + p + 8) = hi;
return;
