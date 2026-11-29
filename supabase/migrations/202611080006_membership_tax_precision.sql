-- The invoice can fit in bigint even when the intermediate tax product cannot.
-- Match the discounted invoice path's exact, half-up rounding in minor units.
do $migration$
declare
  definition text;
  updated text;
begin
  select pg_get_functiondef(
    'public.create_subscription(uuid,uuid,uuid,date,uuid)'::regprocedure
  ) into definition;
  updated := replace(definition,
    'tax=((p.price_minor+p.enrollment_fee_minor)*p.tax_basis_points+5000)/10000;',
    'tax=floor(((p.price_minor::numeric+p.enrollment_fee_minor)*p.tax_basis_points+5000)/10000)::bigint;');
  if updated = definition then
    raise exception 'Could not install the corrected membership tax calculation';
  end if;
  execute updated;
end
$migration$;
