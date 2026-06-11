import { badRequest, json, notFound } from '@/lib/response';
import { getLinkBySlug } from '@/queries/sql/getLinkBySlug';

// Public link-resolution endpoint. Given ?slug=foo, returns the matching
// link record so the frontend can redirect users to the canonical URL.
export async function GET(request: Request) {
  const url = new URL(request.url);
  const slug = url.searchParams.get('slug');

  if (!slug) {
    return badRequest('slug is required');
  }

  const link = await getLinkBySlug(slug);
  if (!link) {
    return notFound();
  }
  return json(link);
}
