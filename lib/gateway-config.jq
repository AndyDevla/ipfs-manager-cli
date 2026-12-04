# Cambiar solamente los campos necesarios para el modo seleccionado.
if $mode == "rpc" or $mode == "combined" then
  .API.HTTPHeaders["Access-Control-Allow-Origin"] = [$domain, "https://webui.ipfs.io"]
  | .API.HTTPHeaders["Access-Control-Allow-Credentials"] = ["true"]
  | .API.Authorizations.api.AuthSecret = ("basic:" + $user + ":" + $pass)
  | .API.Authorizations.api.AllowedPaths = ["/api/v0"]
else . end
| .Addresses.Gateway = "/ip4/127.0.0.1/tcp/8080"
| if $mode == "gateway" or $mode == "combined" then
    # Conservar el orden y todos los transportes/listeners existentes.
    .Addresses.Swarm = ((.Addresses.Swarm // []) as $listeners
      | if $listeners | index("/ip4/0.0.0.0/tcp/8081/ws") then $listeners
        else $listeners + ["/ip4/0.0.0.0/tcp/8081/ws"] end)
  else . end
