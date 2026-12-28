import { verifyRegistrationResponse, verifyAuthenticationResponse } from "npm:@simplewebauthn/server@13.3.3";
import { createPasskeyHandler } from "./handler.mjs";

// Explicit deployment setting: staging and production must use separate exact origins.
// No fallback to the untrusted Origin header.
const url = Deno.env.get("SUPABASE_URL");
// The official domain is public configuration, not a secret. A staging project must
// explicitly configure its own origin; incoming headers never determine the RP ID.
const origin = Deno.env.get("PINTART_PASSKEY_ORIGIN") || (url?.replace(/\/$/, "") === "https://wjxsjhylpnxxvrtbzkij.supabase.co" ? "https://pintart-esmalteria.pintartesmalteriaa.workers.dev" : null);
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const emailKey = Deno.env.get("PINTART_BREVO_API_KEY");
if (!origin || !url || !key || !emailKey) throw Error("Pintart passkey configuration incomplete");
const db = async (action: string, args: Record<string,unknown>) => {
  const r = await fetch(url+"/rest/v1/rpc/pintart_passkey_edge",{
    method:"POST", headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify({action,args}),signal:AbortSignal.timeout(10000)
  });
  if(!r.ok)throw Error("Passkey database request failed");
  return await r.json();
};
const sendCode = async (email: string, pin: string) => {
  const r=await fetch("https://api.brevo.com/v3/smtp/email",{
    method:"POST",headers:{"api-key":emailKey,"Content-Type":"application/json"},
    body:JSON.stringify({sender:{name:"Pintart Esmalteria",email:"pintartesmalteriaa@gmail.com"},to:[{email}],subject:"Pintart | Ative seu acesso rápido",textContent:"Seu código para ativar a biometria é "+pin+". Válido por 10 minutos. Nunca compartilhe este código. Se não solicitou, ignore esta mensagem."}),signal:AbortSignal.timeout(8000)
  });
  return r.ok;
};
Deno.serve(createPasskeyHandler({origin,db,sendCode,verifyRegistration:verifyRegistrationResponse,verifyAuthentication:verifyAuthenticationResponse}));
