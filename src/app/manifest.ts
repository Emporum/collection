import type { MetadataRoute } from "next";

// Served at /manifest.webmanifest; Next adds the <link rel="manifest"> tag itself.
// #10100f is the dark --background token in globals.css (60 3% 6%).
export default function manifest(): MetadataRoute.Manifest {
  return {
    id: "/my",
    name: "Collection — Emporum",
    short_name: "Collection",
    description: "Bill collection tracker",
    start_url: "/my",
    scope: "/",
    display: "standalone",
    background_color: "#10100f",
    theme_color: "#10100f",
    icons: [
      { src: "/icon-192x192.png", sizes: "192x192", type: "image/png", purpose: "any" },
      { src: "/icon-512x512.png", sizes: "512x512", type: "image/png", purpose: "any" },
      // Same art again for Android's shaped icons: the mark sits well inside the safe zone.
      { src: "/icon-512x512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
  };
}
