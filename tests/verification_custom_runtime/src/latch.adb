with System.Atomic_Operations; use System.Atomic_Operations;

package body Latch with SPARK_Mode is
   procedure Try_Set (Item : aliased in out Flag; Done : out Boolean) is
   begin
      Done := not Atomic_Test_And_Set (Item.Is_Set'Address, Mem_Relaxed);
   end Try_Set;
end Latch;
