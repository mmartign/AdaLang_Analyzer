--  FP-223: the value stored through Hi is read by the name of the object
--  Hi renames a part of before Hi is given another.
procedure Precision_Overwritten_Assignment_Renamed_Part_Clean
  (Total : out Integer)
is
   type Pair is array (0 .. 1) of Integer;
   P  : Pair := (others => 3);
   Hi : Integer renames P (1);
begin
   Hi := 1;
   Total := P (1);
   Hi := 2;
   Total := Total + P (1);
end Precision_Overwritten_Assignment_Renamed_Part_Clean;
