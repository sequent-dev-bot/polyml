(* A module with several large immutable objects should stay prelinked. *)
if List.exists (fn arch => PolyML.architecture () = arch) ["Arm64", "X86_64"]
    andalso OS.FileSys.access ("/proc/self/maps", [OS.FileSys.A_READ])
then () else raise NotApplicable;

val path = OS.FileSys.tmpName ();
fun export () =
let
    val fixity = valOf (#lookupFix PolyML.globalNameSpace "+")
    val items = List.tabulate (3, fn i =>
        Universal.tagInject PolyML.SaveState.Tags.fixityTag
            (CharVector.tabulate (5 * 1024 * 1024, fn _ => Char.chr (65 + i)), fixity))
    val _ = PolyML.SaveState.saveModuleBasic (path, items)
    val input = BinIO.openIn path
in
    BinIO.inputAll input before BinIO.closeIn input
end;
val bytes = (export () before OS.FileSys.remove path)
    handle error => (OS.FileSys.remove path; raise error);

(* Native 64-bit module header and segment descriptors. *)
fun word32 offset = PackWord32Little.subVec (bytes, offset div 4);
fun word64 offset = LargeWord.orb (word32 offset, LargeWord.<< (word32 (offset + 4), 0w32));
val table = LargeWord.toInt (word64 24);
val count = LargeWord.toInt (word32 32);
val stride = LargeWord.toInt (word32 16);
val immutable = List.filter (fn offset => word64 offset <> 0w0 andalso word32 (offset + 32) = 0w0)
    (List.tabulate (count, fn i => table + i * stride));
val () =
    case immutable of
        [offset] => if word64 (offset + 48) <> 0w0 then () else raise Fail "immutable segment is not prelinked"
    |   _ => raise Fail ("expected one immutable segment, found " ^ Int.toString (List.length immutable));
