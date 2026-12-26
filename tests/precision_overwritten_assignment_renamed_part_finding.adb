--  At the shape of FP-223: P is read only after Hi is given its second
--  value. Must fire.
procedure Precision_Overwritten_Assignment_Renamed_Part_Finding
  (Total : out Integer)
is
   type Pair is array (0 .. 1) of Integer;
   P  : Pair := (others => 3);
   Hi : Integer renames P (1);
begin
   Hi := 1;
   Total := 0;
   Hi := 2;
   Total := Total + P (1);
end Precision_Overwritten_Assignment_Renamed_Part_Finding;
