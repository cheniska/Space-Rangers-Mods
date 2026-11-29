library gateway_consumer_test;
{$mode delphi}{$H+}
uses xeno_api,gh_client,sol_engine,sol_script_gateway;
function GatewayConsumerEnsure(Host:PXenoPluginHostV1):LongInt;cdecl;
begin
  GeAttach(SolHookConnect(Host),'GatewayConsumerTest');
  Result:=Ord(EnsureScriptRunGateway and EnsureScriptDebugGateway and EnsureScriptCompileGateway and EnsureScriptNativeCallGateways);
end;
exports GatewayConsumerEnsure;
begin end.
