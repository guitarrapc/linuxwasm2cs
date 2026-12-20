// Calls the JIT will not inline because their caller is too big to optimize.
//
// .NET's JIT compiles a method with minimal optimization (MinOpts: no inlining, no register
// allocation across blocks) when it is past any of its size limits: 60,000 bytes of IL, 20,000 IL
// instructions, 2,000 basic blocks, 2,000 locals or 8,000 local references. NativeAOT and
// ReadyToRun compile ahead of time and never drop to MinOpts. So on a RID without the package's
// ReadyToRun images (only IL), such a method calls each [AggressiveInlining] helper it uses
// (W.Ea64G, Ordered.Load, ...) for real: the wasm64 kernel's kw_run has 1,260 W.Ea64G calls.
// Where the package has ReadyToRun images, the JIT keeps their code for such methods, and what
// inlines there is crossgen2's choice (across assemblies only inside one version bubble; cs-linux
// #271's slowdown on linux-x64 was that): cs-linux's scripts/bench/regress.sh measures that one.
//
//   dotnet run --project scripts/minopts-calls -- [--baseline FILE] [--update] [--top N] ASSEMBLY.dll...
//
// Prints each method past a limit with its calls to [AggressiveInlining] methods (of the given
// assemblies and the ones next to them). With --baseline, exits 1 when a method has more of those
// calls than the file says (or is new to the list); --update writes the file instead.
using System.Reflection;
using System.Reflection.Emit;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

string? baselinePath = null;
bool update = false;
int top = 10;
var inputs = new List<string>();
for (int i = 0; i < args.Length; i++)
{
    switch (args[i])
    {
        case "--baseline": baselinePath = args[++i]; break;
        case "--update": update = true; break;
        case "--top": top = int.Parse(args[++i]); break;
        default: inputs.Add(args[i]); break;
    }
}
if (inputs.Count == 0 || (update && baselinePath == null))
{
    Console.Error.WriteLine("usage: minopts-calls [--baseline FILE] [--update] [--top N] ASSEMBLY.dll...");
    return 2;
}

// Limits from the JIT (src/coreclr/jit/compiler.h, DEFAULT_MIN_OPTS_*).
const int MaxCodeSize = 60000, MaxInstrCount = 20000, MaxBbCount = 2000, MaxLvNumCount = 2000, MaxLvRefCount = 8000;

var operandSizes = OperandSizes();
var inliningByAssembly = new Dictionary<string, HashSet<(string Type, string Name)>>(StringComparer.OrdinalIgnoreCase);

HashSet<(string, string)> AggressiveInlining(string assemblyName, string directory)
{
    if (inliningByAssembly.TryGetValue(assemblyName, out var known)) return known;
    var set = new HashSet<(string, string)>();
    inliningByAssembly[assemblyName] = set;
    string path = Path.Combine(directory, assemblyName + ".dll");
    if (!File.Exists(path)) return set;
    using var pe = new PEReader(File.OpenRead(path));
    var md = pe.GetMetadataReader();
    foreach (var h in md.MethodDefinitions)
    {
        var m = md.GetMethodDefinition(h);
        if ((m.ImplAttributes & MethodImplAttributes.AggressiveInlining) != 0)
            set.Add((TypeName(md, m.GetDeclaringType()), md.GetString(m.Name)));
    }
    return set;
}

var found = new SortedDictionary<string, (int Calls, string Why, Dictionary<string, int> ByTarget)>(StringComparer.Ordinal);
foreach (var input in inputs)
{
    string dir = Path.GetDirectoryName(Path.GetFullPath(input))!;
    using var pe = new PEReader(File.OpenRead(input));
    var md = pe.GetMetadataReader();
    string self = md.GetString(md.GetAssemblyDefinition().Name);
    var selfInlining = AggressiveInlining(self, dir);
    foreach (var h in md.MethodDefinitions)
    {
        var m = md.GetMethodDefinition(h);
        if (m.RelativeVirtualAddress == 0) continue;
        var body = pe.GetMethodBody(m.RelativeVirtualAddress);
        var il = body.GetILBytes()!;
        if (il.Length < 4000) continue; // far from every limit
        int locals = 0;
        if (!body.LocalSignature.IsNil)
            locals = md.GetBlobReader(md.GetStandaloneSignature(body.LocalSignature).Signature) is var r && r.ReadSignatureHeader().Kind == SignatureKind.LocalVariables ? r.ReadCompressedInteger() : 0;
        int parameters = m.GetParameters().Count;

        int instrs = 0, lvRefs = 0, blocks = 1, calls = 0;
        var leaders = new HashSet<int>();
        var byTarget = new Dictionary<string, int>();
        for (int pc = 0; pc < il.Length;)
        {
            int opStart = pc;
            ushort code = il[pc++];
            if (code == 0xFE) code = (ushort)(0xFE00 | il[pc++]);
            instrs++;
            if (IsLocalRef(code)) lvRefs++;
            if (!operandSizes.TryGetValue(code, out var operand)) throw new InvalidDataException($"{self}: unknown opcode 0x{code:X} at IL_{opStart:X4}");
            switch (operand)
            {
                case OperandType.InlineSwitch:
                {
                    int n = BitConverter.ToInt32(il, pc);
                    int next = pc + 4 + 4 * n;
                    for (int k = 0; k < n; k++) leaders.Add(next + BitConverter.ToInt32(il, pc + 4 + 4 * k));
                    leaders.Add(next);
                    pc = next;
                    continue;
                }
                case OperandType.ShortInlineBrTarget:
                    leaders.Add(pc + 1 + (sbyte)il[pc]); leaders.Add(pc + 1); pc += 1; continue;
                case OperandType.InlineBrTarget:
                    leaders.Add(pc + 4 + BitConverter.ToInt32(il, pc)); leaders.Add(pc + 4); pc += 4; continue;
                case OperandType.InlineMethod when code is 0x28 or 0x6F: // call, callvirt
                {
                    var target = MetadataTokens.EntityHandle(BitConverter.ToInt32(il, pc));
                    var (asm, type, name) = Resolve(md, target, self);
                    if (asm != null && AggressiveInlining(asm, dir).Contains((type, name)))
                    {
                        calls++;
                        string key = $"{type}.{name}";
                        byTarget[key] = byTarget.GetValueOrDefault(key) + 1;
                    }
                    break;
                }
            }
            pc += OperandSize(operand);
        }
        blocks += leaders.Count;
        int lvNums = locals + parameters;
        var why = new List<string>();
        if (il.Length > MaxCodeSize) why.Add($"IL {il.Length} B");
        if (instrs > MaxInstrCount) why.Add($"{instrs} instructions");
        if (blocks > MaxBbCount) why.Add($"~{blocks} blocks");
        if (lvNums > MaxLvNumCount) why.Add($"{lvNums} locals");
        if (lvRefs > MaxLvRefCount) why.Add($"{lvRefs} local refs");
        if (why.Count == 0) continue;
        // A function of a translated module is named by its index too (F_98.F15769_kw_run), which
        // moves when the module changes: the key is its own name (kw_run).
        string declaring = TypeName(md, m.GetDeclaringType()), methodName = md.GetString(m.Name);
        var function = System.Text.RegularExpressions.Regex.Match(methodName, "^F[0-9]+_(.+)$");
        string id = function.Success && declaring.Contains("/F_", StringComparison.Ordinal) ? $"{self}!{function.Groups[1].Value}" : $"{self}!{declaring}.{methodName}";
        for (int n = 2; found.ContainsKey(id); n++) id = $"{id.Split('#')[0]}#{n}";
        found[id] = (calls, string.Join(", ", why), byTarget);
    }
}

int total = found.Values.Sum(v => v.Calls);
Console.WriteLine($"{found.Count} methods past the JIT's MinOpts limits; {total} calls in them to [AggressiveInlining] methods, which the JIT does not inline there");
foreach (var (method, v) in found.OrderByDescending(kv => kv.Value.Calls).Take(top))
{
    string targets = string.Join(", ", v.ByTarget.OrderByDescending(t => t.Value).Take(4).Select(t => $"{t.Key} {t.Value}"));
    Console.WriteLine($"  {v.Calls,6}  {method} ({v.Why}){(targets.Length > 0 ? ": " + targets : "")}");
}

if (baselinePath == null) return 0;
if (update)
{
    File.WriteAllLines(baselinePath,
        new[] { "# scripts/minopts-calls: calls to [AggressiveInlining] methods in methods the JIT compiles with MinOpts.", "# Remade with --update; CI fails when a method's count grows or a method joins the list." }
        .Concat(found.Select(kv => $"{kv.Value.Calls} {kv.Key}")));
    Console.WriteLine($"wrote {baselinePath}");
    return 0;
}
var baseline = File.ReadLines(baselinePath).Where(l => l.Length > 0 && l[0] != '#')
    .Select(l => l.Split(' ', 2)).ToDictionary(p => p[1], p => int.Parse(p[0]), StringComparer.Ordinal);
int failures = 0;
foreach (var (method, v) in found)
{
    if (!baseline.TryGetValue(method, out int was))
    {
        if (v.Calls == 0) continue;
        Console.WriteLine($"::error::{method} is past the JIT's MinOpts limits ({v.Why}) and has {v.Calls} calls to [AggressiveInlining] methods (not in {baselinePath}), which run as calls under the JIT");
        failures++;
    }
    else if (v.Calls > was)
    {
        Console.WriteLine($"::error::{method} ({v.Why}): {v.Calls} calls to [AggressiveInlining] methods under MinOpts, {was} in {baselinePath}");
        failures++;
    }
    else if (v.Calls < was)
        Console.WriteLine($"::notice::{method}: {v.Calls} calls to [AggressiveInlining] methods under MinOpts, down from {was}: run with --update to lower the baseline");
}
if (failures > 0)
    Console.WriteLine($"{failures} methods have more non-inlined helper calls than {baselinePath}. Make the generator emit the helper's body inline in such methods (or split them below the limits); if the growth is intended, run scripts/minopts-calls with --baseline {baselinePath} --update and commit the file.");
return failures > 0 ? 1 : 0;

static bool IsLocalRef(ushort code) => code is
    (>= 0x02 and <= 0x0E) or 0x0F or 0x10 or 0x11 or 0x12 or 0x13 // ldarg.0-3, ldloc.0-3, stloc.0-3, ldarg.s, ldarga.s, starg.s, ldloc.s, ldloca.s, stloc.s
    or 0xFE09 or 0xFE0A or 0xFE0B or 0xFE0C or 0xFE0D or 0xFE0E; // ldarg, ldarga, starg, ldloc, ldloca, stloc

static (string? Assembly, string Type, string Name) Resolve(MetadataReader md, EntityHandle handle, string self)
{
    switch (handle.Kind)
    {
        case HandleKind.MethodDefinition:
        {
            var m = md.GetMethodDefinition((MethodDefinitionHandle)handle);
            return (self, TypeName(md, m.GetDeclaringType()), md.GetString(m.Name));
        }
        case HandleKind.MemberReference:
        {
            var r = md.GetMemberReference((MemberReferenceHandle)handle);
            string name = md.GetString(r.Name);
            switch (r.Parent.Kind)
            {
                case HandleKind.TypeReference:
                {
                    var (asm, type) = TypeRef(md, (TypeReferenceHandle)r.Parent);
                    return (asm, type, name);
                }
                case HandleKind.TypeDefinition:
                    return (self, TypeName(md, (TypeDefinitionHandle)r.Parent), name);
            }
            return (null, "", name);
        }
        case HandleKind.MethodSpecification:
            return Resolve(md, md.GetMethodSpecification((MethodSpecificationHandle)handle).Method, self);
    }
    return (null, "", "");
}

static (string? Assembly, string Type) TypeRef(MetadataReader md, TypeReferenceHandle h)
{
    var t = md.GetTypeReference(h);
    string name = md.GetString(t.Name);
    string ns = md.GetString(t.Namespace);
    switch (t.ResolutionScope.Kind)
    {
        case HandleKind.AssemblyReference:
            return (md.GetString(md.GetAssemblyReference((AssemblyReferenceHandle)t.ResolutionScope).Name), ns.Length > 0 ? $"{ns}.{name}" : name);
        case HandleKind.TypeReference:
        {
            var (asm, outer) = TypeRef(md, (TypeReferenceHandle)t.ResolutionScope);
            return (asm, $"{outer}/{name}");
        }
        default:
            return (null, name);
    }
}

static string TypeName(MetadataReader md, TypeDefinitionHandle h)
{
    var t = md.GetTypeDefinition(h);
    string name = md.GetString(t.Name);
    var outer = t.GetDeclaringType();
    if (!outer.IsNil) return $"{TypeName(md, outer)}/{name}";
    string ns = md.GetString(t.Namespace);
    return ns.Length > 0 ? $"{ns}.{name}" : name;
}

static Dictionary<ushort, OperandType> OperandSizes()
{
    var map = new Dictionary<ushort, OperandType>();
    foreach (var f in typeof(OpCodes).GetFields(BindingFlags.Public | BindingFlags.Static))
        if (f.GetValue(null) is OpCode op) map[(ushort)op.Value] = op.OperandType;
    return map;
}

static int OperandSize(OperandType t) => t switch
{
    OperandType.InlineNone => 0,
    OperandType.ShortInlineBrTarget or OperandType.ShortInlineI or OperandType.ShortInlineVar => 1,
    OperandType.InlineVar => 2,
    OperandType.InlineI8 or OperandType.InlineR => 8,
    _ => 4,
};
