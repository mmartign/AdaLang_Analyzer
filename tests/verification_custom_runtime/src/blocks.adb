with System.Address_To_Access_Conversions;
with Conversions;

package body Blocks is
   package Header_Conv is new System.Address_To_Access_Conversions (Header);
   package Integer_Conv is
     new System.Address_To_Access_Conversions (Integer);
   package Other_Conv is new Conversions (Header);

   procedure Map
     (Buffer : Header_Access; Count : out Integer; Item : out Header_Access)
   is
      Blocks_Seen : Integer;
   begin
      Blocks_Seen := 1;
      Item := Header_Access (Header_Conv.To_Pointer (Buffer.all'Address));
      Count := Blocks_Seen;
   end Map;

   procedure Map_Other
     (Buffer : Header_Access; Count : out Integer; Item : out Header_Access)
   is
      Others_Seen : Integer;
   begin
      Others_Seen := 1;
      Item := Header_Access (Other_Conv.To_Pointer (Buffer.all'Address));
      Count := Others_Seen;
   end Map_Other;

   procedure Locate
     (Item : Header_Access; Count : out Integer; Same : out Boolean)
   is
      Headers_Seen : Integer;
   begin
      Headers_Seen := 2;
      Same := Header_Conv.To_Address (Header_Conv.Object_Pointer (Item)) =
        Item.all'Address;
      Count := Headers_Seen;
   end Locate;

   procedure Overwrite (Value : out Integer) is
      Local   : Integer := 2;
      Pointer : constant Integer_Conv.Object_Pointer :=
        Integer_Conv.To_Pointer (Local'Address);
   begin
      Pointer.all := 1;
      Value := 10 / (Local - 1);
   end Overwrite;
end Blocks;
