const release = "https://github.com/ddinch/sonosbar/releases/latest/download/SonosBar.dmg";
const dmg = "/downloads/SonosBar.dmg";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.hostname === "www.sonosbar.com" ||
        (url.hostname === "sonosbar.com" && url.protocol !== "https:")) {
      return Response.redirect("https://sonosbar.com" + url.pathname + url.search, 308);
    }
    if (["/download", "/SonosBar.dmg", dmg].includes(url.pathname)) {
      const asset = await env.ASSETS.fetch(new Request(new URL(dmg, url), request));
      if (asset.status === 404) return Response.redirect(release, 302);
      const response = new Response(asset.body, asset);
      response.headers.set("Content-Type", "application/x-apple-diskimage");
      response.headers.set("Content-Disposition", 'attachment; filename="SonosBar.dmg"');
      response.headers.set("Cache-Control", "no-cache");
      response.headers.set("X-Robots-Tag", "noindex");
      response.headers.set("X-Content-Type-Options", "nosniff");
      return response;
    }
    const asset = await env.ASSETS.fetch(request);
    const response = new Response(asset.body, asset);
    if (url.pathname === "/" && asset.ok) {
      response.headers.append("Link", '</llms.txt>; rel="describedby"; type="text/plain"');
    }
    if (url.pathname === "/llms.txt" && asset.ok) {
      response.headers.set("Content-Type", "text/plain; charset=utf-8");
    }
    response.headers.set("X-Content-Type-Options", "nosniff");
    response.headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
    response.headers.set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; object-src 'none'");
    return response;
  }
};
