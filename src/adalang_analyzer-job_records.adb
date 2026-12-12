--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;

package body Adalang_Analyzer.Job_Records is

   package Entry_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Job_Entry);

   Entries : Entry_Vectors.Vector;

   --  The first and the last item of a file Save writes: a file that does
   --  not end with it was not written whole.
   Format_Mark : constant Long_Long_Integer := 16#4144_4C4A_4F42_0001#;

   procedure Add
     (Kind    : Entry_Kind;
      Texts   : Text_Array := (others => <>);
      Numbers : Number_Array := (others => 0)) is
   begin
      Entries.Append ((Kind => Kind, Texts => Texts, Numbers => Numbers));
   end Add;

   procedure Clear is
   begin
      Entries.Clear;
   end Clear;

   function Length return Natural is (Natural (Entries.Length));

   function Element (Index : Positive) return Job_Entry is
     (Entries.Element (Index));

   function Text (Item : Job_Entry; Index : Positive) return String is
     (Ada.Strings.Unbounded.To_String (Item.Texts (Index)));

   procedure Save (Path : String) is
      use Ada.Streams.Stream_IO;
      Part   : constant String := Path & ".part";
      File   : File_Type;
      Output : Stream_Access;
   begin
      Create (File, Out_File, Part);
      Output := Stream (File);
      Long_Long_Integer'Write (Output, Format_Mark);
      Natural'Write (Output, Natural (Entries.Length));
      for Item of Entries loop
         Entry_Kind'Write (Output, Item.Kind);
         Number_Array'Write (Output, Item.Numbers);
         for T of Item.Texts loop
            String'Output (Output, Ada.Strings.Unbounded.To_String (T));
         end loop;
      end loop;
      Long_Long_Integer'Write (Output, Format_Mark);
      Close (File);
      Ada.Directories.Rename (Part, Path);
   end Save;

   procedure Load (Path : String; Success : out Boolean) is
      use Ada.Streams.Stream_IO;
      File  : File_Type;
      Input : Stream_Access;
      Mark  : Long_Long_Integer;
      Count : Natural;
   begin
      Success := False;
      Entries.Clear;
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      Open (File, In_File, Path);
      Input := Stream (File);
      Long_Long_Integer'Read (Input, Mark);
      if Mark = Format_Mark then
         Natural'Read (Input, Count);
         for Index in 1 .. Count loop
            declare
               Item : Job_Entry;
            begin
               Entry_Kind'Read (Input, Item.Kind);
               Number_Array'Read (Input, Item.Numbers);
               for T of Item.Texts loop
                  T := Ada.Strings.Unbounded.To_Unbounded_String
                    (String'Input (Input));
               end loop;
               Entries.Append (Item);
            end;
         end loop;
         Long_Long_Integer'Read (Input, Mark);
         Success := Mark = Format_Mark;
      end if;
      Close (File);
      if not Success then
         Entries.Clear;
      end if;
   exception
      when others =>
         if Is_Open (File) then
            Close (File);
         end if;
         Entries.Clear;
         Success := False;
   end Load;

end Adalang_Analyzer.Job_Records;
