(* An RTS call that collects must keep its caller's code alive.  On Arm64 the
   RTS call stubs kept the return address only in a C callee-save register,
   which the collector does not scan.  saveChild copies the caller's code out
   of its code space, so the collection at the end of saveChild of a large
   heap, or a later fullGC, freed the old copy the call returned into.  A
   child compiles a large function that calls both while holding a large heap
   and then compiles a function of the same size, which would reuse the freed
   code, before returning. *)
case #lookupStruct (PolyML.globalNameSpace) "Unix" of
    SOME _ => ()
|   NONE => raise NotApplicable;

val saveFile = OS.FileSys.tmpName ();

fun large (name, middle) =
    "fun " ^ name ^ " (n: int) =\n\
    \let\n\
    \  val heap = ref (List.tabulate (3000000, fn i => (i, i + 1)))\n" ^
    String.concat (List.tabulate (300, fn i =>
        "  val () = r := (!r * " ^ Int.toString (i + 3) ^ " + n + " ^ Int.toString i ^ ") mod 1000003\n")) ^
    middle ^
    "in List.length (!heap) + !r end;\n";

val script =
    "val r = ref 0;\n\
    \fun compile s =\n\
    \let val i = ref 0\n\
    \in PolyML.compiler (fn () => if !i < size s then SOME (String.sub (s, !i)) before i := !i + 1 else NONE, []) ()\n\
    \end;\n" ^
    large ("f",
        "  val () = PolyML.SaveState.saveChild (\"" ^ String.toString saveFile ^ "\", 0)\n\
        \  val () = PolyML.fullGC ()\n\
        \  val () = compile \"" ^ String.toString (large ("g", "")) ^ "\"\n") ^
    "val () = if f 1 > 0 then () else raise Fail \"f\";\n\
    \val () = OS.Process.exit OS.Process.success;\n";

val proc: (TextIO.instream, TextIO.outstream) Unix.proc =
    Unix.execute(CommandLine.name(), ["--error-exit"]);
val () = TextIO.output(Unix.textOutstreamOf proc, script);
val () = TextIO.closeOut(Unix.textOutstreamOf proc);
val output = TextIO.inputAll(Unix.textInstreamOf proc);
val ok = OS.Process.isSuccess(Unix.reap proc);
val () = OS.FileSys.remove saveFile handle OS.SysErr _ => ();
if ok then () else (print output; raise Fail "returning from an RTS call that collected failed");
