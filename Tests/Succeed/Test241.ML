(* A saved state and its child should restore colliding modules at the
   addresses where they were saved. *)
case #lookupStruct PolyML.globalNameSpace "Unix" of
    SOME _ => ()
|   NONE => raise NotApplicable;
if List.exists (fn arch => PolyML.architecture () = arch) ["Arm64", "X86_64"]
    andalso OS.FileSys.access ("/proc/self/maps", [OS.FileSys.A_READ])
then () else raise NotApplicable;

val dir = OS.FileSys.tmpName ();
val () = OS.FileSys.remove dir;
val () = OS.FileSys.mkDir dir;
fun file name = OS.Path.joinDirFile {dir = dir, file = name};
fun quoted name = "\"" ^ String.toString (file name) ^ "\"";

fun runPoly args script =
let
    val proc: (TextIO.instream, TextIO.outstream) Unix.proc =
        Unix.execute (CommandLine.name (), "--error-exit" :: args)
    val toChild = Unix.textOutstreamOf proc
    val () = TextIO.output (toChild, script ^ "\nval () = OS.Process.exit OS.Process.success;\n")
    val () = TextIO.closeOut toChild
    val fromChild = Unix.textInstreamOf proc
    val output = TextIO.inputAll fromChild
    val () = TextIO.closeIn fromChild
in
    if OS.Process.isSuccess (Unix.reap proc) then output
    else (print output; raise Fail "child Poly/ML failed")
end;

fun writeScript name script =
    let val out = TextIO.openOut (file name)
    in TextIO.output (out, script); TextIO.closeOut out end;

fun saveModule (name, length, letter) =
    "val _ = PolyML.SaveState.saveModuleBasic (" ^ quoted name ^
    ", [Universal.tagInject PolyML.SaveState.Tags.fixityTag\n\
    \  (CharVector.tabulate (" ^ Int.toString length ^ ", fn _ => #\"" ^ letter ^ "\"), fixity)]);\n";

fun loadValue (name, binding) =
    "val [" ^ binding ^ "] = #1 (PolyML.SaveState.loadModuleBasic " ^ quoted name ^ ");\n";

fun readModule name =
    let val input = BinIO.openIn (file name)
    in BinIO.inputAll input before BinIO.closeIn input end;

(* The native 64-bit module format from savestate.cpp. *)
fun word32 bytes offset = PackWord32Little.subVec (bytes, offset div 4);
fun word64 bytes offset = LargeWord.orb
    (word32 bytes offset, LargeWord.<< (word32 bytes (offset + 4), 0w32));
fun prelinkedSegment bytes =
let
    val table = LargeWord.toInt (word64 bytes 24)
    val count = LargeWord.toInt (word32 bytes 32)
    val stride = LargeWord.toInt (word32 bytes 16)
    fun find i =
        if i >= count then raise Fail "fixture has no prelinked segment"
        else
            let val off = table + i * stride
            in
                if word64 bytes off <> 0w0 andalso word32 bytes (off + 32) = 0w0
                    andalso word64 bytes (off + 48) <> 0w0
                then off else find (i + 1)
            end
in
    find 0
end;

fun overlapModules () =
let
    val a = readModule "A.pmo"
    val b = readModule "B.pmo"
    val aInfo = prelinkedSegment a
    val bAddress = prelinkedSegment b + 48
    val aStart = word64 a (aInfo + 48)
    val address = LargeWord.andb (aStart, LargeWord.notb 0wxFFFF) + 0wx10000 +
        LargeWord.andb (word64 b bAddress, 0wxFFFF)
    val () = if address < aStart + word64 a (aInfo + 8) then ()
             else raise Fail "module A's range is too small"
    (* A is always loaded first. B cannot map at this address, so its
       relocation table replaces the pointers written for its old address. *)
    val bytes = Word8Array.tabulate (Word8Vector.length b, fn i => Word8Vector.sub (b, i))
    val () = PackWord32Little.update (bytes, bAddress div 4, address)
    val () = PackWord32Little.update (bytes, bAddress div 4 + 1, LargeWord.>> (address, 0w32))
    val out = BinIO.openOut (file "B.pmo")
in
    BinIO.output (out, Word8Array.vector bytes); BinIO.closeOut out
end;

fun load name = "val () = PolyML.SaveState.loadState " ^ quoted name ^ ";\n";

fun mapped name =
    "val () = let val s = TextIO.openIn \"/proc/self/maps\"\n\
    \              val maps = TextIO.inputAll s before TextIO.closeIn s\n\
    \          in if String.isSubstring (" ^ quoted name ^ " ^ \"\\n\") maps then ()\n\
    \             else raise Fail \"expected a file-backed module\" end;\n";

(* Vary anonymous allocation between the fork children. Otherwise a fresh
   child can happen to reuse the parent's anonymous fallback address. *)
val reserveAnonymous =
    "val () = let open Foreign\n\
    \    val mmap = buildCall6 (getSymbol (loadExecutable ()) \"mmap\",\n\
    \        (cPointer, cSize, cInt, cInt, cInt, cInt64), cPointer)\n\
    \    fun reserve () =\n\
    \        if Memory.voidStar2Sysword (mmap (Memory.null, 1, 0, 0x22, ~1, 0)) = SysWord.notb 0w0\n\
    \        then raise Fail \"anonymous reservation failed\" else ()\n\
    \    in reserve (); reserve (); reserve (); reserve () end;\n";

fun check () =
let
    (* Structure exports also contain mutable namespace records. Use values
       tagged with a tag that is already part of the executable. *)
    val _ = runPoly [] ("val SOME fixity = #lookupFix PolyML.globalNameSpace \"+\";\n" ^
        saveModule ("A.pmo", 300000, "a") ^ saveModule ("B.pmo", 80, "b"))
    val () = overlapModules ()
    val () = writeScript "save-parent.ML"
        (loadValue ("A.pmo", "a") ^ mapped "A.pmo" ^ loadValue ("B.pmo", "b") ^
         "fun text value = #1 (Universal.tagProject PolyML.SaveState.Tags.fixityTag value);\n\
         \val pair = (text a, text b);\n\
         \val () = PolyML.SaveState.saveChildWithModules (" ^ quoted "parent" ^ ", 0);\n")
    val () = writeScript "save-child.ML" (load "parent" ^
        "val child = (String.size (#1 pair), #2 pair);\n\
        \val () = PolyML.SaveState.saveChild (" ^ quoted "child" ^ ", 1);\n")
    val () = writeScript "load-child.ML" (reserveAnonymous ^ load "child" ^
        "val () = if child = (300000, CharVector.tabulate (80, fn _ => #\"b\")) andalso\n\
        \            String.sub (#1 pair, 299999) = #\"a\" then ()\n\
        \         else raise Fail \"bad values after reloading colliding modules\";\n" ^
        mapped "B.pmo")
    (* Fresh fork children share the executable's addresses even on PIE builds. *)
    val output = runPoly ["--debug", "savetime"]
        ("fun run path = case Posix.Process.fork () of\n\
         \    NONE => (use path; OS.Process.exit OS.Process.success)\n\
         \  | SOME pid => (case Posix.Process.waitpid (Posix.Process.W_CHILD pid, []) of\n\
         \        (_, Posix.Process.W_EXITED) => () | _ => raise Fail path);\n\
         \val () = List.app run [" ^ quoted "save-parent.ML" ^ ", " ^
            quoted "save-child.ML" ^ ", " ^ quoted "load-child.ML" ^ "];\n")
    val lines = String.fields (fn c => c = #"\n") output
    fun unmoved name count =
        let
            val prefix = "LOAD: " ^ file name ^ ": "
            val loads = List.filter (String.isPrefix prefix) lines
        in
            List.length loads = count andalso List.all (String.isPrefix (prefix ^ "0 of ")) loads
        end
in
    if unmoved "parent" 2 andalso unmoved "child" 1 then ()
    else (print output; raise Fail "a colliding module moved when the state was reloaded")
end;

fun clean () =
    (List.app (fn name => OS.FileSys.remove (file name) handle OS.SysErr _ => ())
        ["A.pmo", "B.pmo", "parent", "child", "save-parent.ML", "save-child.ML", "load-child.ML"];
     OS.FileSys.rmDir dir);

val () = (check () handle e => (clean (); raise e)) before clean ();
