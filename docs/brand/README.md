# M365 Assess brand assets

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="banner-dark.png">
  <img src="banner-light.png" width="100%" alt="M365 Assess — Read-only security checks for Microsoft 365">
</picture>

Use **M365 Assess** in headings and prose. Use `M365-Assess` for the repository, module name and commands such as `Install-Module M365-Assess`.

| Asset | Use |
| --- | --- |
| [SVG icon](../../src/M365-Assess/assets/m365-assess-logo.svg) | Source for the folded M and check used in the banners and social preview. |
| [Transparent PNG](../../src/M365-Assess/assets/m365-assess-logo.png) | 512 × 512 icon for the PowerShell Gallery. Keep this path stable for already published versions. |
| [Light banner](banner-light.png) · [Dark banner](banner-dark.png) | 1920 × 480 exports for GitHub's light and dark appearances. |
| [Social preview](social-preview.png) | 1280 × 640 image for sharing the repository. Upload it separately in the repository settings when releasing new artwork. |

The mark uses cobalt `#2864FF`, indigo `#233BC4` and turquoise `#00C7AC`. Keep the space between the two folds transparent. On high-contrast surfaces use the single-color silhouette in black or white.

## Updating the artwork

1. Edit the SVG, preserving its square view box. Export it on transparent pixels at 512 × 512 for the Gallery.
2. Open [artwork.html](artwork.html) locally in a browser with Segoe UI Variable installed. Capture the `main` element with a transparent background. Use the default page and [#dark](artwork.html#dark) at 1.5× scale for the two banners, then [#social](artwork.html#social) at 1× for the social preview.
3. Check the [repository README](../../README.md) in light and dark mode at desktop and mobile widths. Verify the Gallery icon stays legible at small sizes.
