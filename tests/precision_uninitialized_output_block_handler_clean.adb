--  A block, with or without declarations, completes by its statements or
--  by one of its handlers: an out parameter that both set is set after it
--  ("begin Skip_Line (F); Close (F); Success := True; exception when
--  others => Close (F); Success := False; end;", adacovex's
--  Parse_And_Cache_HLR, acx-B), as is one that the handler sets before it
--  returns.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Uninitialized_Output_Block_Handler_Clean
  (Path : String; Success : out Boolean; Count : out Natural)
is
   procedure Parse (Name : String; Done : out Boolean) is
      F : File_Type;
   begin
      begin
         Open (F, In_File, Name);
      exception
         when others =>
            Done := False;
            return;
      end;
      begin
         Skip_Line (F);
         Close (F);
         Done := True;
      exception
         when others =>
            Close (F);
            Done := False;
      end;
   end Parse;

   procedure Lines (Name : String; N : out Natural) is
   begin
      declare
         F : File_Type;
      begin
         Open (F, In_File, Name);
         Skip_Line (F);
         Close (F);
         N := 1;
      exception
         when Name_Error =>
            N := 0;
         when others =>
            N := 0;
      end;
   end Lines;
begin
   Parse (Path, Success);
   Lines (Path, Count);
end Precision_Uninitialized_Output_Block_Handler_Clean;
