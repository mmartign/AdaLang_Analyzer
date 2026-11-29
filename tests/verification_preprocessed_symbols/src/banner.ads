package Banner with SPARK_Mode is
   procedure Show (Text : out String; Last : out Natural)
   with Pre => Text'Length >= 64;

   procedure Log (Message : String)
   with Pre => Message'Length <= 32;
end Banner;
