package body Reserved_Word_Identifier_Clean is
   protected body Counter is
      entry Wait when Count > 0 is
      begin
         REQUEUE Wait;
      end Wait;
   end Counter;

   procedure Bump (X : aliased in out Integer) is
   begin
      X := X + 1;
   end Bump;
end Reserved_Word_Identifier_Clean;
