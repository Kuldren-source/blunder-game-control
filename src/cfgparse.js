// Finds every value in a JSON or INI file with its exact position, so saving changes only what you touched.
function parseJson(t){const out=[];let i=0;
 const ws=()=>{while(/\s/.test(t[i])||t.charCodeAt(i)===0xFEFF)i++};
 const str=()=>{const s=i;i++;while(t[i]!=='"'){if(i>=t.length)throw 0;if(t[i]==='\\')i++;i++}i++;return JSON.parse(t.slice(s,i))};
 const val=p=>{ws();const s=i,c=t[i];
  if(c==='{'){i++;ws();if(t[i]==='}'){i++;return}for(;;){ws();const k=str();ws();if(t[i++]!==':')throw 0;val([...p,k]);ws();if(t[i]===','){i++;continue}if(t[i]==='}'){i++;return}throw 0}}
  if(c==='['){i++;ws();if(t[i]===']'){i++;return}let n=0;for(;;){val([...p,n++]);ws();if(t[i]===','){i++;continue}if(t[i]===']'){i++;return}throw 0}}
  let v;if(c==='"')v=str();else{while(i<t.length&&!/[\s,}\]]/.test(t[i]))i++;v=JSON.parse(t.slice(s,i))}
  out.push({key:p.join('/'),s,e:i,v,type:v===null?'null':typeof v})};
 val([]);return out}
function parseIni(t){const out=[];let sec='',pos=0;const seen={};
 for(const line of t.split('\n')){const l=line.replace(/\r$/,'');let m;
  if(m=/^\s*\[(.+)\]\s*$/.exec(l))sec=m[1];
  else if(!/^\s*;/.test(l)&&(m=/^(\s*[^=]+?)=(.*)$/.exec(l))){const key=sec+'/'+m[1].trim(),s=pos+l.indexOf('=')+1,r=m[2];
   if(!seen[key]){seen[key]=1;const b=/^(true|false)$/i.test(r),n=/^-?\d+(\.\d+)?$/.test(r);out.push({key,s,e:s+r.length,v:b?/^t/i.test(r):n?+r:r,type:b?'boolean':n?'number':'string'})}}
  pos+=line.length+1}return out}
const parseCfg=(t,f)=>f==='ini'?parseIni(t):parseJson(t);
function lit(v,type,f){if(f==='ini')return type==='boolean'?(v?'True':'False'):String(v).replace(/[\r\n]/g,' ');return type==='string'?JSON.stringify(String(v)):String(v)}
// changes: {key:{v,type}}; keys the file does not have yet are added in the right place
function patchCfg(t,f,ch){const at=parseCfg(t,f),done={},ed=[];
 for(const x of at)if(ch[x.key]!==undefined){ed.push([x.s,x.e,lit(ch[x.key].v,ch[x.key].type,f)]);done[x.key]=1}
 ed.sort((a,b)=>b[0]-a[0]);for(const[s,e,n]of ed)t=t.slice(0,s)+n+t.slice(e);
 for(const k in ch){if(done[k])continue;const c=k.lastIndexOf('/'),name=k.slice(c+1),n=lit(ch[k].v,ch[k].type,f);
  if(f==='ini'){const h='['+k.slice(0,c)+']',i=t.indexOf(h);if(i<0)t=t.replace(/\s*$/,'')+'\r\n\r\n'+h+'\r\n'+name+'='+n+'\r\n';else{const j=t.indexOf('\n',i);t=j<0?t+'\r\n'+name+'='+n+'\r\n':t.slice(0,j+1)+name+'='+n+'\r\n'+t.slice(j+1)}}
  else if(c<0){const i=t.lastIndexOf('}'),b=t.slice(0,i).replace(/\s*$/,'');t=b+(b.endsWith('{')?'':',')+'\n  '+JSON.stringify(name)+': '+n+'\n'+t.slice(i)}}
 return t}
