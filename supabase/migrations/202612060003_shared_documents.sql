-- Invoice and receipt PDFs sent to members over WhatsApp. Where WhatsApp
-- cannot take the file itself (web browsers, iOS), the app uploads the PDF to
-- gym/<invoices|receipts>/<document id>.pdf and sends a time-limited signed
-- link in the message. The bucket stays private: only finance staff of the
-- gym can upload or sign links, and only for documents that still exist.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('shared-documents','shared-documents',false,5242880,array['application/pdf']);

create function private.shared_document_allowed(p_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select coalesce(array_length(storage.foldername(p_name),1),0)=2
    and exists(select 1 from public.gyms g where g.id::text=(storage.foldername(p_name))[1]
      and private.has_role(g.id,array['owner','admin','manager','receptionist']::public.gym_role[])
      and case (storage.foldername(p_name))[2]
        when 'invoices' then exists(select 1 from public.invoices i
          where i.gym_id=g.id and i.id::text||'.pdf'=storage.filename(p_name))
        when 'receipts' then exists(select 1 from public.receipts r
          where r.gym_id=g.id and r.id::text||'.pdf'=storage.filename(p_name))
        else false end)
$$;
revoke all on function private.shared_document_allowed(text) from public,anon;
grant execute on function private.shared_document_allowed(text) to authenticated;

create policy shared_document_read on storage.objects for select to authenticated using (
  bucket_id='shared-documents' and private.shared_document_allowed(name));
create policy shared_document_upload on storage.objects for insert to authenticated with check (
  bucket_id='shared-documents' and private.shared_document_allowed(name));
create policy shared_document_replace on storage.objects for update to authenticated using (
  bucket_id='shared-documents' and private.shared_document_allowed(name)) with check (
  bucket_id='shared-documents' and private.shared_document_allowed(name));
