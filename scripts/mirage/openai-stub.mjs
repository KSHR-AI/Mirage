/**
 * A local stand-in for the parts of OpenAI that Mirage for iOS uses: ChatGPT
 * sign-in, the model list, and the Responses API. Development only.
 *
 * It enforces the documented contract instead of accepting anything, so a
 * request it accepts has the shape OpenAI documents. It proves nothing about
 * OpenAI's real behavior. Contract sources:
 * https://developers.openai.com/siwc/token-sharing-open-source/sign-in
 * https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
 *
 * Words in a prompt trigger failures: "usage limit", "not eligible",
 * "unavailable", "cut off", and "refuse". "slowly" makes it take longer. In a
 * change, "misfit" and "typo" send edits that don't fit or don't parse.
 */
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { setTimeout as sleep } from "node:timers/promises";
import { pathToFileURL } from "node:url";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

const RESOURCE = "https://api.openai.com/v1";
const PLAN_SCOPE = "chatgpt.tokens.use.direct";
const SCOPES = `openid profile email offline_access resource.invoke ${PLAN_SCOPE}`;
const UNSUPPORTED = [
  "background",
  "conversation",
  "max_output_tokens",
  "max_tool_calls",
  "metadata",
  "moderation",
  "multi_agent",
  "previous_response_id",
  "prompt",
  "prompt_cache_retention",
  "safety_identifier",
  "temperature",
  "top_logprobs",
  "top_p",
  "truncation",
  "user",
];

const sample = (name) =>
  readFileSync(new URL(`./samples/${name}.html`, import.meta.url), "utf8");
const random = () => randomBytes(24).toString("base64url");

/** @param {{ port: number, chunkDelay?: number }} options */
export async function startStub({ port, chunkDelay = 60 }) {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  // A new key needs a new ID, or Mirage would check tokens with the old one.
  const kid = random();
  const jwk = {
    ...(await exportJWK(publicKey)),
    kid,
    alg: "RS256",
    use: "sig",
  };
  let issuer = "";
  const codes = new Map();
  const refreshTokens = new Map();
  const accessTokens = new Map();

  const json = (response, status, body) =>
    response
      .writeHead(status, { "content-type": "application/json" })
      .end(JSON.stringify(body));
  const refuse = (response, param) =>
    json(response, 400, {
      error: {
        message: "Invalid authorize request",
        type: "invalid_request_error",
        param,
        code: "invalid_authorize_request",
      },
    });

  function checkAuthorize(query) {
    if (!/^http:\/\/127\.0\.0\.1:\d+\/auth\/callback$/.test(query.redirect_uri))
      return "redirect_uri";
    if (query.response_type !== "code") return "response_type";
    if (query.resource !== RESOURCE) return "resource";
    if (query.code_challenge_method !== "S256") return "code_challenge_method";
    if (!/^[\w-]{43}$/.test(query.code_challenge ?? ""))
      return "code_challenge";
    if (!query.state) return "state";
    if (!query.nonce) return "nonce";
    if (!/^urn:uuid:[0-9a-f-]{36}$/.test(query.ext_agent_host_id ?? ""))
      return "ext_agent_host_id";
    if (query.client_id === "dynamic_agent_client")
      return query.agent_name_hint ? null : "agent_name_hint";
    if (query.agent_name_hint) return "agent_name_hint";
    // Recognized by shape, so sign-ins keep working after a restart.
    return /^oaiapp_stub\w{32}$/.test(query.client_id) ? null : "client_id";
  }

  function authorizePage(query) {
    const link = (choice, label, style = "") => {
      const url = new URL("/api/accounts/decide", issuer);
      url.search = new URLSearchParams({ ...query, choice }).toString();
      return `<a class="${style}" href="${url.toString().replaceAll("&", "&amp;")}">${label}</a>`;
    };
    return `<!doctype html><meta name="viewport" content="width=device-width"><title>Test sign-in</title>
<style>body{font:17px -apple-system,sans-serif;margin:0;padding:48px 24px;text-align:center;color:#111}h1{font-size:26px}p{color:#666}a{display:block;margin:12px 0;padding:15px;border-radius:26px;border:1px solid #ccc;color:#111;text-decoration:none}a.main{background:#111;color:#fff}</style>
<h1>Local test sign-in</h1><p>This is not ChatGPT. Pick an account to test with.</p>
${link("plus", "Test user with Plus", "main")}${link("free", "Test user without a plan")}${link("identity", "Don’t share my plan")}${link("deny", "Cancel")}`;
  }

  async function tokens(grant) {
    const { clientId, choice, nonce } = grant;
    const access = random();
    const refresh = random();
    const scope =
      choice === "identity" ? "openid profile email offline_access" : SCOPES;
    accessTokens.set(access, { choice, scope });
    refreshTokens.set(refresh, grant);
    const idToken = await new SignJWT({
      email: `${choice}@example.com`,
      name: "Test User",
      ...(nonce ? { nonce } : {}),
    })
      .setProtectedHeader({ alg: "RS256", kid })
      .setIssuer(issuer)
      .setAudience(clientId)
      .setSubject(`stub-${choice}`)
      .setIssuedAt()
      .setExpirationTime("1h")
      .sign(privateKey);
    return {
      access_token: access,
      refresh_token: refresh,
      id_token: idToken,
      token_type: "Bearer",
      expires_in: 3600,
      scope,
    };
  }

  async function exchange(form, response) {
    const denied = (error) => json(response, 400, { error });
    if (form.resource !== RESOURCE) return denied("invalid_target");
    if (form.grant_type === "refresh_token") {
      const grant = refreshTokens.get(form.refresh_token);
      refreshTokens.delete(form.refresh_token);
      if (!grant || grant.clientId !== form.client_id)
        return denied("invalid_grant");
      return json(response, 200, await tokens({ ...grant, nonce: undefined }));
    }
    const grant = codes.get(form.code);
    codes.delete(form.code);
    const challenge = createHash("sha256")
      .update(form.code_verifier ?? "")
      .digest("base64url");
    if (
      form.grant_type !== "authorization_code" ||
      !grant ||
      grant.clientId !== form.client_id ||
      grant.redirectUri !== form.redirect_uri ||
      grant.challenge !== challenge
    ) {
      return denied("invalid_grant");
    }
    return json(response, 200, await tokens(grant));
  }

  function decide(query, response) {
    const back = new URL(query.redirect_uri);
    back.searchParams.set("state", query.state);
    if (query.choice === "deny") {
      back.searchParams.set("error", "access_denied");
    } else {
      const isNew = query.client_id === "dynamic_agent_client";
      const clientId = isNew
        ? `oaiapp_stub${randomUUID().replaceAll("-", "")}`
        : query.client_id;
      const code = random();
      codes.set(code, {
        clientId,
        choice: query.choice,
        nonce: query.nonce,
        redirectUri: query.redirect_uri,
        challenge: query.code_challenge,
      });
      back.searchParams.set("code", code);
      if (isNew) back.searchParams.set("client_id", clientId);
    }
    response.writeHead(302, { location: back.toString() }).end();
  }

  function checkInference(body) {
    if (body.store !== false) return "store";
    if (body.stream !== true) return "stream";
    if (!Array.isArray(body.input)) return "input";
    if (body.input.some((item) => item.role === "system")) return "input";
    if (body.model !== "stub-large" && body.model !== "stub-small")
      return "model";
    return UNSUPPORTED.find((field) => field in body) ?? null;
  }

  async function respond(body, session, response) {
    const fail = (status, code, param) =>
      json(response, status, {
        error: { code, param, message: `Stub: ${code}` },
      });
    if (!session.scope.includes(PLAN_SCOPE))
      return fail(403, "chatpass_v2_scope_not_authorized");
    const param = checkInference(body);
    if (param)
      return fail(400, "subscription_sharing_unsupported_capability", param);

    const text = body.input.map((item) => String(item.content)).join("\n");
    const [request] = text.split("CURRENT CODE");
    if (session.choice === "free" || /not eligible/i.test(request))
      return fail(403, "subscription_sharing_user_not_eligible");
    if (/usage limit/i.test(request))
      return fail(429, "subscription_sharing_usage_limit_exceeded");
    if (/unavailable/i.test(request))
      return fail(503, "subscription_sharing_usage_unavailable");

    response.writeHead(200, { "content-type": "text/event-stream" });
    const send = (type, extra = {}) =>
      response.write(
        `event: ${type}\ndata: ${JSON.stringify({ type, ...extra })}\n\n`,
      );
    send("response.created");
    await sleep(chunkDelay * 20);

    let output;
    const current = text.split("CURRENT CODE\n")[1];
    if (/refuse/i.test(request)) {
      output = "I can’t help make that. Try describing a different app.";
    } else if (current && request.includes("<<<<<<< FIND")) {
      const accent = current.match(/--accent: #\w+/)?.[0];
      const edit = (find, replace) =>
        `<<<<<<< FIND\n${find}\n=======\n${replace}\n>>>>>>> REPLACE\n`;
      output = [
        /misfit/i.test(request) && edit("not in the code", ""),
        /typo/i.test(request) && edit("</script>", "if (</script>"),
        accent && edit(accent, "--accent: #b388ff"),
        edit("</style>", "canvas { filter: hue-rotate(65deg); }\n</style>"),
      ]
        .filter(Boolean)
        .join("\n");
    } else if (current) {
      output = current
        .replace(/--accent: #\w+/g, "--accent: #b388ff")
        .replace("</style>", "canvas { filter: hue-rotate(65deg); }\n</style>");
      if (/^Remix/.test(request))
        output = output.replace(
          /"name":"([^"]{1,22})[^"]*"/,
          '"name":"$1 Turbo"',
        );
    } else {
      output = sample(
        /rhythm|beat/i.test(request)
          ? "beat-tap"
          : /stack|tower|pancake/i.test(request)
            ? "pancake-tower"
            : /taxi|traffic|drive/i.test(request)
              ? "neon-taxi"
              : /game|star|catch/i.test(request)
                ? "star-catcher"
                : /breath|calm|meditat/i.test(request)
                  ? "breathe"
                  : "tip-split",
      );
    }
    const size = Math.ceil(output.length / 70);
    for (let at = 0; at < output.length; at += size) {
      if (response.destroyed) return;
      if (/cut off/i.test(request) && at > output.length / 3)
        return response.destroy();
      send("response.output_text.delta", {
        delta: output.slice(at, at + size),
      });
      await sleep(/slowly/i.test(request) ? chunkDelay * 8 : chunkDelay);
    }
    send("response.completed", { response: { status: "completed" } });
    response.end();
  }

  const server = createServer(async (request, response) => {
    const url = new URL(request.url, issuer);
    const query = Object.fromEntries(url.searchParams);
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = Buffer.concat(chunks).toString();
    const session = accessTokens.get(
      request.headers.authorization?.replace(/^Bearer /, ""),
    );

    switch (`${request.method} ${url.pathname}`) {
      case "GET /.well-known/jwks.json":
        return json(response, 200, { keys: [jwk] });
      case "GET /api/accounts/authorize": {
        const problem = checkAuthorize(query);
        if (problem) return refuse(response, problem);
        return response
          .writeHead(200, { "content-type": "text/html; charset=utf-8" })
          .end(authorizePage(query));
      }
      case "GET /api/accounts/decide":
        if (checkAuthorize(query)) return refuse(response, null);
        return decide(query, response);
      case "POST /api/accounts/oauth/token":
        return exchange(
          Object.fromEntries(new URLSearchParams(body)),
          response,
        );
      case "POST /api/accounts/oauth/revoke":
        refreshTokens.delete(new URLSearchParams(body).get("token"));
        return response.writeHead(200).end();
      case "GET /v1/models":
        if (!session) return json(response, 401, { detail: "Unauthorized" });
        return json(response, 200, {
          models: [
            {
              slug: "stub-large",
              display_name: "Test model",
              visibility: "list",
            },
            {
              slug: "stub-small",
              display_name: "Test model mini",
              visibility: "list",
            },
            { slug: "stub-hidden", display_name: "Hidden", visibility: "hide" },
          ],
        });
      case "POST /v1/responses":
        if (!session) return json(response, 401, { detail: "Unauthorized" });
        return respond(JSON.parse(body), session, response);
      default:
        return json(response, 404, { error: "not_found" });
    }
  });
  await new Promise((resolve) => server.listen(port, "127.0.0.1", resolve));
  issuer = `http://localhost:${server.address().port}`;
  return { issuer, close: () => server.close() };
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { issuer } = await startStub({
    port: Number(process.env.PORT ?? 4010),
  });
  console.log(`OpenAI stub listening on ${issuer}`);
}
