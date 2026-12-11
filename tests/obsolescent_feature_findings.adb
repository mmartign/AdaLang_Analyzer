--  Ada 83 forms that later editions made obsolescent (RM Annex J), in a
--  source of the default edition: each is an Obsolescent_Feature finding
--  (12).
with Text_IO;
with Unchecked_Conversion;
procedure Obsolescent_Feature_Findings is
   type Word is range 0 .. 255;
   type Status is record
      Ready : Boolean;
   end record;
   for Status use record at mod 2;
      Ready at 0 range 0 .. 0;
   end record;

   type Volts is delta 0.125 range 0.0 .. 10.0;
   subtype Coarse_Volts is Volts delta 0.5;

   Port : Word := 0;
   for Port use at 16#FF00#;
   pragma Shared (Port);
   pragma Suppress (Range_Check, On => Word);

   function To_Word is new Unchecked_Conversion (Character, Word);

   Mask : constant Integer := 16:FF:;
   Text : constant String := %abc%;
   Level : Coarse_Volts := 0.0;
begin
   case Mask is
      when 1 ! 2 => Port := To_Word (ASCII.NUL);
      when others => null;
   end case;
   Text_IO.Put_Line (Text);
   Level := Level + 0.5;
exception
   when Numeric_Error =>
      null;
end Obsolescent_Feature_Findings;
