(* A fork child can collect with several ML threads and exit normally. *)
case #lookupStruct PolyML.globalNameSpace "Unix" of
    SOME _ => ()
|   NONE => raise NotApplicable;

local
    structure T = Thread.Thread
    structure M = Thread.Mutex
    structure C = Thread.ConditionVar
    structure P = Posix.Process

    fun checkChild run =
        case P.fork() of
            NONE =>
                ((run(); OS.Process.exit OS.Process.success)
                 handle e =>
                     (TextIO.output(TextIO.stdErr, General.exnMessage e ^ "\n");
                      P.exit 0w1))
        |   SOME pid =>
                let
                    val child = P.W_CHILD pid
                    val deadline = Time.+(Time.now(), Time.fromSeconds 20)
                    fun wait () =
                        case P.waitpid_nh(child, []) of
                            SOME (_, P.W_EXITED) => ()
                        |   SOME _ => raise Fail "fork child failed"
                        |   NONE =>
                                if Time.<(Time.now(), deadline)
                                then (OS.Process.sleep(Time.fromMilliseconds 10); wait())
                                else
                                    (P.kill(P.K_PROC pid, Posix.Signal.kill);
                                     P.waitpid(child, []);
                                     raise Fail "fork child did not exit")
                in
                    wait()
                end

    val lock = M.mutex()
    val changed = C.conditionVar()
    val ready = ref false
    val stop = ref false
    val parentThread = T.fork(fn () =>
        (M.lock lock; ready := true; C.signal changed;
         while not (!stop) do C.wait(changed, lock);
         M.unlock lock), [])

    fun threadedChild () =
        let
            val () = if T.isActive parentThread then raise Fail "parent thread survived fork" else ()
            val () = if T.isActive(T.self()) then () else raise Fail "fork caller lost its identity"
            val mutex = M.mutex()
            val change = C.conditionVar()
            val started = ref 0
            val collect = ref false
            val finished = ref 0

            fun worker () =
                (M.lock mutex; started := !started + 1; C.broadcast change;
                 while not (!collect) do C.wait(change, mutex);
                 M.unlock mutex;
                 PolyML.fullGC();
                 M.lock mutex; finished := !finished + 1; C.broadcast change;
                 M.unlock mutex)

            val threads = List.tabulate(3, fn _ => T.fork(worker, []))
        in
            M.lock mutex;
            while !started <> length threads do C.wait(change, mutex);
            PolyML.fullGC();
            collect := true;
            C.broadcast change;
            while !finished <> length threads do C.wait(change, mutex);
            M.unlock mutex;
            while List.exists T.isActive threads do OS.Process.sleep(Time.fromMilliseconds 1)
        end

    fun finish () =
        (M.lock lock; stop := true; C.signal changed; M.unlock lock;
         while T.isActive parentThread do
             OS.Process.sleep(Time.fromMilliseconds 1))
in
    val () =
        (M.lock lock;
         while not (!ready) do C.wait(changed, lock);
         M.unlock lock;
         (checkChild PolyML.fullGC; checkChild threadedChild)
             handle e => (finish(); raise e);
         finish())
end;
