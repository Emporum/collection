const http=require("http");
http.createServer((q,s)=>{const m=q.url.match(/^\/(auth|rest)\/v1(\/.*)$/); if(!m){s.writeHead(404);return s.end();}
 const up=http.request({port:m[1]==="auth"?9999:3001,path:m[2],method:q.method,headers:q.headers},r=>{s.writeHead(r.statusCode,r.headers);r.pipe(s);});
 up.on("error",()=>{s.writeHead(502);s.end();}); q.pipe(up);}).listen(8000);
