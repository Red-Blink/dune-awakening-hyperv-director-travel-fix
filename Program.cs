using Mono.Cecil;
using Mono.Cecil.Cil;

if (args.Length != 2)
{
    Console.Error.WriteLine("usage: director-travel-fix INPUT OUTPUT");
    return 2;
}

var resolver = new DefaultAssemblyResolver();
resolver.AddSearchDirectory(Path.GetDirectoryName(Path.GetFullPath(args[0]))!);
using var assembly = AssemblyDefinition.ReadAssembly(args[0], new ReaderParameters
{
    AssemblyResolver = resolver,
});

PatchTrustedTravelAuthentication(assembly.MainModule);
PatchRedirectedTravelCompletion(assembly.MainModule);
assembly.Write(args[1]);
return 0;

static void PatchTrustedTravelAuthentication(ModuleDefinition module)
{
    var type = module.GetType("BattlegroupDirector.Travel.ServerAuthenticator")
        ?? throw new InvalidOperationException("ServerAuthenticator type was not found.");
    var method = type.Methods.Single(candidate => candidate.Name == "IsRequestsPasswordOrTokenValid");
    var body = method.Body;
    var processor = body.GetILProcessor();

    var getPasswordCall = body.Instructions.Single(instruction =>
        instruction.OpCode == OpCodes.Callvirt
        && instruction.Operand is MethodReference called
        && called.Name == "Invoke"
        && called.DeclaringType.Name.Contains("GetServerLoginPasswordDelegate", StringComparison.Ordinal));
    var passwordStore = getPasswordCall.Next;
    if (passwordStore is null || !IsStoreLocal(passwordStore.OpCode))
    {
        throw new InvalidOperationException("Could not locate destination password local.");
    }

    var requestPasswordLocal = body.Variables[0];
    var destinationPasswordLocal = body.Variables[1];
    var resume = passwordStore.Next ?? throw new InvalidOperationException("Authentication method has no continuation.");
    var getFlow = module.GetType("BattlegroupDirector.Travel.TravelRequest")
        ?.Properties.Single(property => property.Name == "Flow").GetMethod
        ?? throw new InvalidOperationException("TravelRequest.Flow getter was not found.");
    var isNullOrEmpty = module.ImportReference(typeof(string).GetMethod(nameof(string.IsNullOrEmpty), [typeof(string)])!);

    var injected = new[]
    {
        processor.Create(OpCodes.Ldarg_1),
        processor.Create(OpCodes.Callvirt, getFlow),
        processor.Create(OpCodes.Ldc_I4_1),
        processor.Create(OpCodes.Bne_Un, resume),
        processor.Create(OpCodes.Ldloc, requestPasswordLocal),
        processor.Create(OpCodes.Call, isNullOrEmpty),
        processor.Create(OpCodes.Brfalse, resume),
        processor.Create(OpCodes.Ldloc, destinationPasswordLocal),
        processor.Create(OpCodes.Call, isNullOrEmpty),
        processor.Create(OpCodes.Brtrue, resume),
        processor.Create(OpCodes.Ldloc, destinationPasswordLocal),
        processor.Create(OpCodes.Stloc, requestPasswordLocal),
    };

    foreach (var instruction in injected)
    {
        processor.InsertBefore(resume, instruction);
    }
}

static void PatchRedirectedTravelCompletion(ModuleDefinition module)
{
    var serverType = module.GetType("BattlegroupDirector.Travel.Server")
        ?? throw new InvalidOperationException("Server type was not found.");
    var completionType = module.GetType("BattlegroupDirector.Travel.TravelCompletion")
        ?? throw new InvalidOperationException("TravelCompletion type was not found.");
    var partitionType = module.GetType("BattlegroupDirector.Database.WorldPartition")
        ?? throw new InvalidOperationException("WorldPartition type was not found.");
    var method = serverType.Methods.Single(candidate => candidate.Name == "HandleTravelCompletion");
    var body = method.Body;
    var processor = body.GetILProcessor();

    var trySpendCall = body.Instructions.Single(instruction =>
        instruction.OpCode == OpCodes.Callvirt
        && instruction.Operand is MethodReference called
        && called.Name == "TrySpendTravelGrant");
    var successBranch = trySpendCall.Next;
    if (successBranch is null || successBranch.OpCode != OpCodes.Brtrue_S)
    {
        throw new InvalidOperationException("Could not locate travel completion success branch.");
    }

    var failure = successBranch.Next
        ?? throw new InvalidOperationException("Travel completion method has no failure path.");
    var success = (Instruction)successBranch.Operand;
    var errorLocal = body.Variables[2];
    var returnDimensionLocal = body.Variables[1];
    var getServerId = completionType.Properties.Single(property => property.Name == "ServerID").GetMethod;
    var getFlowId = completionType.Properties.Single(property => property.Name == "FlowId").GetMethod;
    var getPartition = serverType.Properties.Single(property => property.Name == "Partition").GetMethod;
    var getPartitionServerId = partitionType.Properties.Single(property => property.Name == "ServerId").GetMethod;
    var stringEquals = module.ImportReference(typeof(string).GetMethod(
        nameof(string.Equals),
        [typeof(string), typeof(string)])!);
    var isNullOrEmpty = module.ImportReference(typeof(string).GetMethod(
        nameof(string.IsNullOrEmpty),
        [typeof(string)])!);

    var injected = new[]
    {
        processor.Create(OpCodes.Ldloc, errorLocal),
        processor.Create(OpCodes.Ldstr, "sb2G2$ No completion record for the player."),
        processor.Create(OpCodes.Call, stringEquals),
        processor.Create(OpCodes.Brfalse, failure),
        processor.Create(OpCodes.Ldarg_1),
        processor.Create(OpCodes.Callvirt, getFlowId),
        processor.Create(OpCodes.Call, isNullOrEmpty),
        processor.Create(OpCodes.Brtrue, failure),
        processor.Create(OpCodes.Ldarg_1),
        processor.Create(OpCodes.Callvirt, getServerId),
        processor.Create(OpCodes.Ldarg_0),
        processor.Create(OpCodes.Call, getPartition),
        processor.Create(OpCodes.Callvirt, getPartitionServerId),
        processor.Create(OpCodes.Call, stringEquals),
        processor.Create(OpCodes.Brfalse, failure),
        processor.Create(OpCodes.Ldloca, returnDimensionLocal),
        processor.Create(OpCodes.Initobj, returnDimensionLocal.VariableType),
        processor.Create(OpCodes.Br, success),
    };

    foreach (var instruction in injected)
    {
        processor.InsertBefore(failure, instruction);
    }
}

static bool IsStoreLocal(OpCode opCode)
{
    return opCode == OpCodes.Stloc
        || opCode == OpCodes.Stloc_S
        || opCode == OpCodes.Stloc_0
        || opCode == OpCodes.Stloc_1
        || opCode == OpCodes.Stloc_2
        || opCode == OpCodes.Stloc_3;
}
