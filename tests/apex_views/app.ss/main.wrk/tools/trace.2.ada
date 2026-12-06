--  A unit in a subdirectory of the view, which is read with the others.
with Ada.Text_IO;
procedure Trace (Message : String) is
begin
   Ada.Text_IO.Put_Line (Message);
end Trace;
