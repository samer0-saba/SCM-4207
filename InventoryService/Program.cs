using Grpc.Core;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Inventory;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

var builder = WebApplication.CreateBuilder(args);
builder.WebHost.ConfigureKestrel(k => {
    k.ListenAnyIP(5101, o => o.Protocols=HttpProtocols.Http2);
    k.ListenAnyIP(5102, o => o.Protocols=HttpProtocols.Http1);
});
builder.Services.AddGrpc();
var app = builder.Build();
var stocks=InventoryState.Stocks;
var gate=InventoryState.Gate;
string key=Environment.GetEnvironmentVariable("JWT_SECRET")??throw new InvalidOperationException("JWT_SECRET must be configured.");
string issuer=Environment.GetEnvironmentVariable("JWT_ISSUER")??"SCM-4207", audience=Environment.GetEnvironmentVariable("JWT_AUDIENCE")??"SCM-4207";
byte[] Decode(string s){s=s.Replace('-','+').Replace('_','/');return Convert.FromBase64String(s+new string('=',(4-s.Length%4)%4));}
bool Auth(HttpRequest r,out string role){role="";var t=r.Headers.Authorization.ToString().Replace("Bearer ","");try{var p=t.Split('.');var data=JsonDocument.Parse(Encoding.UTF8.GetString(Decode(p[1])));var exp=data.RootElement.GetProperty("exp").GetInt64();role=data.RootElement.GetProperty("role").GetString()??"";var sig=Convert.ToBase64String(new HMACSHA256(Encoding.UTF8.GetBytes(key)).ComputeHash(Encoding.ASCII.GetBytes(p[0]+"."+p[1]))).TrimEnd('=').Replace('+','-').Replace('/','_');return sig==p[2]&&exp>DateTimeOffset.UtcNow.ToUnixTimeSeconds()&&data.RootElement.GetProperty("iss").GetString()==issuer&&data.RootElement.GetProperty("aud").GetString()==audience;}catch{return false;}}
app.MapGrpcService<InventoryGrpcService>();
app.MapGet("/openapi.json",()=>Results.Content("""{"openapi":"3.0.3","info":{"title":"SCM-4207 Inventory API","version":"1.0"},"security":[{"bearerAuth":[]}],"paths":{"/inventory":{"get":{"responses":{"200":{"description":"Inventory resources"}}},"post":{"security":[{"bearerAuth":[]}],"requestBody":{"required":true,"content":{"application/json":{"schema":{"$ref":"#/components/schemas/Resource"}}}},"responses":{"201":{"description":"Created"},"400":{"description":"Invalid capacity"},"409":{"description":"Duplicate resource"}}}},"/inventory/{id}":{"parameters":[{"name":"id","in":"path","required":true,"schema":{"type":"string"}}],"get":{"responses":{"200":{"description":"Resource"},"404":{"description":"Not found"}}},"put":{"security":[{"bearerAuth":[]}],"responses":{"200":{"description":"Updated"},"403":{"description":"Admin role required"},"404":{"description":"Not found"}}},"delete":{"security":[{"bearerAuth":[]}],"responses":{"204":{"description":"Deleted"},"403":{"description":"Admin role required"},"404":{"description":"Not found"}}}}},"components":{"securitySchemes":{"bearerAuth":{"type":"http","scheme":"bearer","bearerFormat":"JWT"}},"schemas":{"Resource":{"type":"object","required":["resourceId","remaining"],"properties":{"resourceId":{"type":"string"},"remaining":{"type":"integer","minimum":0}}}}}}""","application/json"));
app.MapGet("/inventory/{id}",(string id,HttpRequest r)=>{if(!Auth(r,out _))return Results.Unauthorized();lock(gate)return stocks.TryGetValue(id,out var n)?Results.Ok(new{resourceId=id,remaining=n}):Results.NotFound();});
app.MapGet("/inventory",(HttpRequest r)=>{if(!Auth(r,out _))return Results.Unauthorized();lock(gate)return Results.Ok(stocks.Select(x=>new{resourceId=x.Key,remaining=x.Value}));});
app.MapPost("/inventory",(ResourceChange m,HttpRequest r)=>{if(!Auth(r,out _))return Results.Unauthorized();if(string.IsNullOrWhiteSpace(m.ResourceId)||m.Remaining<0||m.ResourceId=="4207-R1"&&m.Remaining<2)return Results.BadRequest();lock(gate){if(stocks.ContainsKey(m.ResourceId))return Results.Conflict();stocks[m.ResourceId]=m.Remaining;return Results.Created($"/inventory/{m.ResourceId}",new{resourceId=m.ResourceId,remaining=m.Remaining});}});
app.MapPut("/inventory/{id}",(string id,ResourceChange m,HttpRequest r)=>{if(!Auth(r,out var role))return Results.Unauthorized();if(role!="admin")return Results.StatusCode(403);if(m.Remaining<0||id=="4207-R1"&&m.Remaining<2)return Results.BadRequest();lock(gate){if(!stocks.ContainsKey(id))return Results.NotFound();stocks[id]=m.Remaining;return Results.Ok(new{resourceId=id,remaining=m.Remaining});}});
app.MapDelete("/inventory/{id}",(string id,HttpRequest r)=>{if(!Auth(r,out var role))return Results.Unauthorized();if(role!="admin")return Results.StatusCode(403);lock(gate){if(!stocks.Remove(id))return Results.NotFound();return Results.NoContent();}});
app.Run();

static class InventoryState {
    public static readonly object Gate=new();
    public static readonly Dictionary<string,int> Stocks=new(){{"4207-R1",4227},{"4207-R2",4232},{"4207-R3",4237}};
    public static readonly HashSet<string> ReleasedTransactions=new();
}
sealed class InventoryGrpcService:global::Inventory.Inventory.InventoryBase {
    public override Task<Availability> CheckAvailability(ResourceRequest r,ServerCallContext c){lock(InventoryState.Gate){if(!InventoryState.Stocks.TryGetValue(r.ResourceId,out var n))throw new RpcException(new Status(StatusCode.NotFound,"unknown resource"));return Task.FromResult(new Availability{Success=true,Remaining=n});}}
    public override Task<Availability> Reserve(QuantityRequest r,ServerCallContext c){lock(InventoryState.Gate){if(r.Quantity<=0)throw new RpcException(new Status(StatusCode.InvalidArgument,"quantity must be positive"));if(!InventoryState.Stocks.TryGetValue(r.ResourceId,out var n))throw new RpcException(new Status(StatusCode.NotFound,"unknown resource"));if(r.ResourceId=="4207-R1"?n-r.Quantity<2:n<r.Quantity)throw new RpcException(new Status(StatusCode.ResourceExhausted,"insufficient inventory"));InventoryState.Stocks[r.ResourceId]=n-r.Quantity;return Task.FromResult(new Availability{Success=true,Remaining=n-r.Quantity});}}
    public override Task<Availability> Release(QuantityRequest r,ServerCallContext c){lock(InventoryState.Gate){if(r.Quantity<=0)throw new RpcException(new Status(StatusCode.InvalidArgument,"quantity must be positive"));if(!InventoryState.Stocks.ContainsKey(r.ResourceId))throw new RpcException(new Status(StatusCode.NotFound,"unknown resource"));if(string.IsNullOrWhiteSpace(r.TransactionId))throw new RpcException(new Status(StatusCode.InvalidArgument,"transaction_id is required"));if(!InventoryState.ReleasedTransactions.Add(r.TransactionId))throw new RpcException(new Status(StatusCode.AlreadyExists,"duplicate release"));InventoryState.Stocks[r.ResourceId]+=r.Quantity;return Task.FromResult(new Availability{Success=true,Remaining=InventoryState.Stocks[r.ResourceId]});}}
}
record ResourceChange(string ResourceId,int Remaining);
record Move(string ResourceId,int Quantity);
