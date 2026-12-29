import type { MetadataRoute } from "next";

// Only static public product and policy pages belong in this sitemap.
// Do not add account, conversation, media or user-generated content URLs.
const publicPaths = ["/", "/guidelines", "/terms", "/privacy"] as const;

export default function sitemap(): MetadataRoute.Sitemap {
  return publicPaths.map((pathname) => ({
    url: new URL(pathname, "https://agore.vercel.app").href,
  }));
}
