pragma Ada_83;
--  The same forms in a source that says it is of Ada 83, where they are
--  the language itself: no Obsolescent_Feature finding, no
--  No_Compiler_Extensions finding for pragma Shared (pragma Ada_83 is
--  GNAT's own: one), and no Lowercase_Keyword finding for identifiers that
--  are reserved words only since Ada 95 (they are Reserved_Word_Identifier
--  findings).
with Text_IO;
with Unchecked_Conversion;
procedure Obsolescent_Feature_Clean is
   type Word is range 0 .. 255;
   Port : Word := 0;
   for Port use at 16#FF00#;
   pragma Shared (Port);

   function To_Word is new Unchecked_Conversion (Character, Word);

   Protected : Integer := 1;
   Interface : Integer := 2;
   Mask : constant Integer := 16:FF:;
begin
   case Mask is
      when 1 ! 2 => Port := To_Word (ASCII.NUL);
      when others => null;
   end case;
   Text_IO.Put_Line (Integer'Image (Protected + Interface));
exception
   when Numeric_Error =>
      null;
end Obsolescent_Feature_Clean;
