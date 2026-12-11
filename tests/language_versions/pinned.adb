pragma Ada_2012;
--  Ada 2012 by its configuration pragma, which the project switch does not
--  override: the "or" form of Use_Membership is reported.
procedure Pinned (Code : Integer; Kind : out Integer) is
begin
   Kind := 0;
   if Code = 1 or Code = 2 then
      Kind := 1;
   end if;
end Pinned;
