(* The signal thread's RTS call allocates its result before it waits.  A GC
   during the wait drops the thread's allocation area, so returning to ML
   finds a new one and may collect again.  That collection must still see the
   result: it freed the pair and the signal thread called through a stale
   handler.  A child takes signals while other threads allocate and collect. *)
case #lookupStruct (PolyML.globalNameSpace) "Posix" of
    SOME _ => ()
|   NONE => raise NotApplicable;

val script =
    "val handled = ref 0;\n\
    \val stop = ref false;\n\
    \fun handler n = if n = 10 then handled := !handled + 1 else raise Fail \"bad signal\";\n\
    \val _ = Signal.signal (Posix.Signal.usr1, Signal.SIG_HANDLE handler);\n\
    \val self = Posix.Process.K_PROC (Posix.ProcEnv.getpid ());\n\
    \fun sender () = if !stop then ()\n\
    \    else (Posix.Process.kill (self, Posix.Signal.usr1); OS.Process.sleep (Time.fromMicroseconds 200); sender ());\n\
    \val keep = Array.array (1000, ref 0);\n\
    \fun allocator i = if !stop then ()\n\
    \    else (Array.update (keep, i mod 1000, ref i); ignore (List.tabulate (1000, fn j => ref j)); allocator (i + 1));\n\
    \fun collector () = if !stop then () else (PolyML.fullGC (); collector ());\n\
    \val _ = Thread.Thread.fork (sender, []);\n\
    \val _ = List.tabulate (4, fn _ => Thread.Thread.fork (fn () => allocator 0, []));\n\
    \val _ = Thread.Thread.fork (collector, []);\n\
    \fun wait () = if !handled >= 20000 then () else (OS.Process.sleep (Time.fromMilliseconds 10); wait ());\n\
    \val () = wait ();\n\
    \val () = stop := true;\n\
    \val () = print \"handled\\n\";\n";

val proc: (TextIO.instream, TextIO.outstream) Unix.proc =
    Unix.execute(CommandLine.name(), ["-q", "--error-exit"]);
val () = TextIO.output(Unix.textOutstreamOf proc, script);
val () = TextIO.closeOut(Unix.textOutstreamOf proc);
val output = TextIO.inputAll(Unix.textInstreamOf proc);
val ok = OS.Process.isSuccess(Unix.reap proc) andalso String.isSubstring "handled\n" output;
if ok then () else (print output; raise Fail "signal handler call after a collection failed");
