package Latch with SPARK_Mode is
   type Flag is record
      Is_Set : aliased Boolean := False;
   end record;

   procedure Try_Set (Item : aliased in out Flag; Done : out Boolean);
end Latch;
