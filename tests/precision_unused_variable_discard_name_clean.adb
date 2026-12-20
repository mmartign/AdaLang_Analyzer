--  FP-221: the names say that the objects are not to be used, as GNAT takes
--  them for its own warnings.
with Ada.Text_IO;

procedure Precision_Unused_Variable_Discard_Name_Clean is

   function Run return Integer is
   begin
      Ada.Text_IO.Put_Line ("run");
      return 1;
   end Run;

   Ignored   : constant Integer := Run;
   Dummy_2   : Integer;
   Unused_OK : constant Integer := Run;
   Junk      : Integer;
   Discarded : constant Integer := Run;
begin
   null;
end Precision_Unused_Variable_Discard_Name_Clean;
