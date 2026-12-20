using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
if(args.Length<2) { Console.WriteLine("Usage: DemoClient <ws-url> <jwt> [resource]"); return; }
using var ws=new ClientWebSocket();
ws.Options.SetRequestHeader("Authorization","Bearer "+args[1]);
await ws.ConnectAsync(new Uri(args[0]),CancellationToken.None);
var sub=Encoding.UTF8.GetBytes(JsonSerializer.Serialize(new {resourceId=args.Length>2?args[2]:"4207-R1"}));
await ws.SendAsync(sub,WebSocketMessageType.Text,true,CancellationToken.None);
var buf=new byte[4096];
while(ws.State==WebSocketState.Open){ var r=await ws.ReceiveAsync(buf,CancellationToken.None); Console.WriteLine(Encoding.UTF8.GetString(buf,0,r.Count)); }
