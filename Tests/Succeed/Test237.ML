(* PolyML.exportSmall writes a shared object once and resolves references round a cycle. *)

fun verify true = ()
|   verify false = raise Fail "wrong";

(* A tagged value is exported as the single word. *)
val wordBytes = Word8Vector.length (PolyML.exportSmall 0);
fun word (image, i) = Word8VectorSlice.vector (Word8VectorSlice.slice (image, i * wordBytes, SOME wordBytes));
fun index n = Word8Vector.tabulate (wordBytes, fn 0 => Word8.fromInt n | _ => 0w0);

local
    val r = ref 7
    val image = PolyML.exportSmall (r, r)
in
    (* The ref (length, 7), the pair (length, ref, ref), then the root. *)
    val () = verify (Word8Vector.length image = 6 * wordBytes)
    val () = verify (word (image, 1) = PolyML.exportSmall 7)
    val () = verify (word (image, 3) = index 2 andalso word (image, 4) = index 2)
    val () = verify (word (image, 5) = index 4)
end;

datatype cycle = Cycle of cycle list ref;
local
    val r = ref []
    val () = r := [Cycle r]
    val image = PolyML.exportSmall r
in
    (* This compiler represents Cycle r by r itself.  The list cell (length,
       back to the ref, nil), the ref (length, cell), then the root. *)
    val () = verify (Word8Vector.length image = 6 * wordBytes)
    val () = verify (word (image, 1) = index 4)
    val () = verify (word (image, 4) = index 2 andalso word (image, 5) = index 4)
end;
