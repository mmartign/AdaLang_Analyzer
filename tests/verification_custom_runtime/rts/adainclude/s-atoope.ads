--  The run-time library of the custom-runtime project: a
--  System.Atomic_Operations that is not the toolchain's, as a kernel's own
--  run-time has (Ironclad's source/rts/s-atoope.ads). See
--  run_verification.sh.
with System;

package System.Atomic_Operations with Preelaborate is
   Mem_Relaxed : constant := 0;
   Mem_Seq_Cst : constant := 5;

   subtype Mem_Model is Integer range Mem_Relaxed .. Mem_Seq_Cst;

   function Atomic_Test_And_Set
     (Pointer : System.Address;
      Model   : Mem_Model := Mem_Seq_Cst) return Boolean;
   pragma Import (Intrinsic, Atomic_Test_And_Set, "__atomic_test_and_set");
end System.Atomic_Operations;
