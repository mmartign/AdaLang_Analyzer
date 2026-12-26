--  At the shape of FP-223: neither the object nor any renaming of it is
--  read after the value is stored through Hi. Must fire.
procedure Precision_Dead_Store_Renamed_Part_Finding (Total : out Integer) is
   type Pair is array (0 .. 1) of Integer;
   P  : Pair := (others => 3);
   Lo : Integer renames P (0);
   Hi : Integer renames P (1);
begin
   Total := P (0) + Lo;
   Hi := 1;
end Precision_Dead_Store_Renamed_Part_Finding;
