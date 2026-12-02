package body Verification_Case_Choices with SPARK_Mode is

   procedure Need_Busy is null;

   procedure Need_Active (S : State_T) is null;

   procedure Need_Two (X : Integer) is null;

   procedure Need_Small (X : Integer) is null;

   procedure Need_Other (X : Integer) is null;

   procedure Need_Limit (X : Integer) is null;

   procedure Param (Y : Integer) is
   begin
      case Y is
         when 2 =>
            Need_Two (Y);
         when others =>
            null;
      end case;
   end Param;

   procedure Global is
   begin
      case Status is
         when Busy =>
            Need_Busy;
         when others =>
            null;
      end case;
   end Global;

   procedure Local (Flag : Boolean) is
      subtype Pair_T is Integer range 2 .. 3;
      Current : Pair_T := 3;
   begin
      if Flag then
         Current := 2;
      end if;
      case Current is
         when 2 =>
            Need_Two (Current);
         when 3 =>
            null;
      end case;
   end Local;

   procedure Multi (S : State_T) is
   begin
      case S is
         when Busy | Done =>
            Need_Active (S);
         when Idle | Failed =>
            null;
      end case;
   end Multi;

   procedure Ranges (Y : Integer; R : out Small_T) is
   begin
      case Y is
         when 1 .. 10 =>
            Need_Small (Y);
            R := Y;
         when others =>
            R := 1;
      end case;
   end Ranges;

   procedure Rest (Y : Integer) is
   begin
      case Y is
         when 2 =>
            null;
         when 4 .. 6 =>
            null;
         when others =>
            Need_Other (Y);
      end case;
   end Rest;

   procedure Named (Y : Integer) is
   begin
      case Y is
         when Limit =>
            Need_Limit (Y);
         when Low .. 6 =>
            Need_Small (Y);
         when others =>
            null;
      end case;
   end Named;

   procedure In_Loop (Y : Integer) is
   begin
      for I in 1 .. 3 loop
         case Y is
            when 2 =>
               Need_Two (Y);
            when others =>
               null;
         end case;
      end loop;
   end In_Loop;

end Verification_Case_Choices;
