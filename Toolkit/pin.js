export async function resolvePin(input) {
  let u = new URL(input)
  for (let n=0;n<8;n++) {
    if (u.protocol !== "https:" || u.port || u.username || u.password ||
        !/^(?:pin\.it|(?:[\w-]+\.)*pinterest\.(?:com|[a-z]{2}|(?:co|com)\.[a-z]{2}))$/.test(u.hostname)) break
    const id = u.hostname !== "pin.it" && u.pathname.match(/^\/pin\/(?:[^/]+--)?(\d{1,30})\/?$/)?.[1]
    if (id) return id
    const r = await fetch(u,{redirect:"manual",signal:AbortSignal.timeout(15000)})
    await r.body?.cancel()
    if (!r.headers.has("location")) break
    u = new URL(r.headers.get("location"), u)
  }
  throw Error("Open the Pin in Pinterest and paste its full pinterest.com/pin/ link.")
}
export async function imagePin(id,folder) {
  const url = new URL("https://www.pinterest.com/resource/PinResource/get/")
  url.searchParams.set("data",JSON.stringify({options:{id,field_set_key:"unauth_react_main_pin"}}))
  const r = await fetch(url,{headers:{"X-Pinterest-PWS-Handler":"www/[username].js"},redirect:"error",signal:AbortSignal.timeout(20000)})
  if (!r.ok) throw Error("Pinterest could not load this public Pin ("+r.status+").")
  const data = (await r.json()).resource_response?.data
  const images = data?.images || {}
  const best = images.orig || Object.values(images).sort((a,b)=>b.width-a.width)[0]
  if (!best?.url || !/^https:\/\/i\.pinimg\.com\//.test(best.url)) throw Error("No downloadable public image on this Pin.")
  console.log("TITLE Pinterest "+id)
  const file = await fetch(best.url,{redirect:"error",signal:AbortSignal.timeout(60000)})
  const type = file.headers.get("content-type")?.split(";")[0]
  const ext = new Map([["image/jpeg","jpg"],["image/png","png"],["image/webp","webp"],["image/gif","gif"],["image/avif","avif"]]).get(type)
  if (!file.ok || !ext) throw Error("Pinterest did not return a supported image.")
  const bytes = new Uint8Array(await file.arrayBuffer())
  if (!bytes.length) throw Error("Empty image.")
  const name = folder+"/Pinterest-"+id+"."+ext
  await Deno.writeFile(name,bytes,{createNew:true})
  console.log("FILE "+name)
}
if (import.meta.main) {
  try {
    const [url,format,folder] = Deno.args
    const id = await resolvePin(url)
    if (format === "Image") await imagePin(id,folder)
    else console.log("https://www.pinterest.com/pin/"+id+"/")
  } catch(e) {
    console.error("ERROR: "+(e instanceof Deno.errors.AlreadyExists ? "Image already saved in this folder." : e.message))
    Deno.exit(1)
  }
}
