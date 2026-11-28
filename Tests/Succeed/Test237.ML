(* A fork child can collect with several ML threads and exit normally. *)
case #lookupStruct PolyML.globalNameSpace "Unix" of
    SOME _ => ()
|   NONE => raise NotApplicable;

local
    structure T = Thread.Thread
    structure M = Thread.Mutex
    structure C = Thread.ConditionVar
    structure P = Posix.Process

    fun checkWithin seconds run =
        case P.fork() of
            NONE =>
                ((run(); OS.Process.exit OS.Process.success)
                 handle e =>
                     (TextIO.output(TextIO.stdErr, General.exnMessage e ^ "\n");
                      P.exit 0w1))
        |   SOME pid =>
                let
                    val child = P.W_CHILD pid
                    val deadline = Time.+(Time.now(), Time.fromSeconds seconds)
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

    val checkChild = checkWithin 20

    val lock = M.mutex()
    val changed = C.conditionVar()
    val ready = ref false
    val stop = ref false
    val parentThread = T.fork(fn () =>
        (M.lock lock; ready := true; C.signal changed;
         while not (!stop) do C.wait(changed, lock);
         M.unlock lock), [])

    fun threadedChild nested () =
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
            while List.exists T.isActive threads do OS.Process.sleep(Time.fromMilliseconds 1);
            if nested then checkWithin 10 (threadedChild false) else ();
            M.lock mutex;
            started := 0;
            collect := false;
            ignore(T.fork(worker, []));
            while !started = 0 do C.wait(change, mutex);
            M.unlock mutex
        end

    fun foreignChild (createSymbol, joinSymbol) () =
        let
            open Foreign
            val create: Memory.voidStar * Memory.voidStar *
                        (Memory.voidStar -> Memory.voidStar) closure * Memory.voidStar -> int =
                buildCall4(createSymbol, (cPointer, cPointer, cFunction, cPointer), cInt)
            val join = buildCall2(joinSymbol, (cPointer, cPointer), cInt)
            val called = ref false
            val mutex = M.mutex()
            val change = C.conditionVar()
            val callback = buildCallback1(cPointer, cPointer)
                (fn arg =>
                    (PolyML.fullGC();
                     M.lock mutex; called := true; C.signal change; M.unlock mutex;
                     arg))
            val thread = Memory.malloc(Word.fromInt(SysWord.wordSize div 8))
        in
            if create(thread, Memory.null, callback, Memory.null) = 0 then ()
            else raise Fail "pthread_create failed";
            M.lock mutex;
            while not (!called) do C.wait(change, mutex);
            M.unlock mutex;
            if join(Memory.getAddress(thread, 0w0), Memory.null) = 0 then ()
            else raise Fail "pthread_join failed";
            Memory.free thread
        end

    fun pthreadSymbols () =
        let
            val executable = Foreign.loadExecutable()
        in
            SOME (Foreign.getSymbol executable "pthread_create",
                  Foreign.getSymbol executable "pthread_join")
        end handle Foreign.Foreign _ => NONE

    fun finish () =
        (M.lock lock; stop := true; C.signal changed; M.unlock lock;
         while T.isActive parentThread do
             OS.Process.sleep(Time.fromMilliseconds 1))
in
    val () =
        (M.lock lock;
         while not (!ready) do C.wait(changed, lock);
         M.unlock lock;
         (checkChild PolyML.fullGC; checkChild T.exit; checkChild (threadedChild true);
          Option.app (checkChild o foreignChild) (pthreadSymbols()))
             handle e => (finish(); raise e);
         finish())
end;
