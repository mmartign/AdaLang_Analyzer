--  Ada 2012 by the switch the project gives this source: the "or" form of
--  Use_Membership is reported.
procedure Modern (Code : Integer; Kind : out Integer) is
begin
   Kind := 0;
   if Code = 1 or Code = 2 then
      Kind := 1;
   end if;
end Modern;
