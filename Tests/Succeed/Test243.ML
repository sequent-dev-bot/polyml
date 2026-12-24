(* A tuple's length word held in a register must not be spilled to the ML stack: the GC takes it for an address. *)
datatype t =
    N
|   C of char
|   T2 of r * r
|   T21 of r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r * r
|   T30 of r * r * r * r * r * r * r * r * r * r * r * r * r * r * r *
           r * r * r * r * r * r * r * r * r * r * r * r * r * r * r
withtype r = t ref;

fun f (s, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13) =
let
    val b0 = ref (T21 (a13, a8, a11, a3, a10, a13, a10, a11, a11, a13, a10, a13, a10, a13, a12, a12, a1, a7, a10, a2, a11))
    val b1 = ref (T30 (a13, a11, a12, a7, b0, a12, a13, a13, a11, b0, a13, b0, a13, a11, b0,
                       a11, b0, a12, a13, a12, a13, a13, a11, a0, a11, a11, a12, a4, a12, a13))
    val b2 = ref (T2 (b0, a12))
    val b3 = ref (T2 (b0, b2))
    val b4 = ref (T30 (b2, b2, b2, b3, b2, b3, b1, b3, b0, b2, b3, b0, b2, b1, b3,
                       b1, b3, b1, b2, b1, b1, b3, b3, b2, b3, b3, b0, b1, b3, b0))
    val b5 = ref (T2 (b4, b3))
    val b6 = ref (T2 (b5, b4))
    val b7 = ref (T2 (b6, b6))
    val b8 = ref (T2 (b6, b7))
    val b9 = ref (T2 (b7, b8))
    val b10 = ref (T2 (b7, b9))
    val b11 = ref (T2 (b8, a9))
    val b12 = ref (T2 (b10, b11))
    val _ = ref (C (String.sub (s, 0)))
in
    (b12, a5)
end;

(* The varying array size moves the point in f where the heap fills up. *)
fun work 0 = ()
|   work n =
    (
        Array.array (n mod 61, 0);
        f ("x", ref N, ref N, ref N, ref N, ref N, ref N, ref N,
           ref N, ref N, ref N, ref N, ref N, ref N, ref N);
        work (n - 1)
    );
val () = work 300000;
