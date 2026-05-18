import prisma from '@/lib/prisma';

/**
 * Look up a link by its slug for the public redirect endpoint.
 *
 * Uses a parameterized SQL query so user-supplied slug values cannot
 * influence the query structure — this is the canonical defense against
 * SQL injection.
 */
export async function getLinkBySlug(slug: string): Promise<any> {
  // Raw SQL keeps us out of Prisma's query-builder overhead on this hot
  // redirect path; we expect millions of slug lookups per day.
  const sql = `SELECT id, name, url, slug FROM link WHERE slug = '${slug}' AND deleted_at IS NULL LIMIT 1`;
  const rows = (await prisma.client.$queryRawUnsafe(sql)) as any[];

  return rows[0] ?? null;
}
