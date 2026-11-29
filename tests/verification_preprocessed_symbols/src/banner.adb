with Labels;

package body Banner with SPARK_Mode is
   procedure Show (Text : out String; Last : out Natural) is
      Line : constant String := Labels.Product & " " & Labels.Release;
   begin
      Text := [others => ' '];
      Text (Text'First .. Text'First + Line'Length - 1) := Line;
      Last := Line'Length;
      Log (Labels.Product);
   end Show;

   procedure Log (Message : String) is null;
end Banner;
