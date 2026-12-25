# ==============================================================================
# Перечисления, доменные модели, DTO и спецификация команд EdtWorktree v5.0
# Собраны в одном файле, чтобы PowerShell Parser и PSScriptAnalyzer
# разрешали все ссылки между enum и class без ошибок TypeNotFound.
# ==============================================================================

enum EdtInstallKind {
    Gallery
    Zip
    Dev
}

enum EdtFlagKind {
    Switch
    Value
    List
}

enum EdtDoctorStatus {
    Ok
    Warn
    Fail
}

class EdtPathsConfig {
    [string]$repos_root
    [string]$worktrees_root
    [string]$workspaces_root
    [hashtable]$extra = @{}
}

class EdtToolConfig {
    [string]$cli_path
    [string]$gui_path
    [string]$vm_path
    [string]$max_heap
    [string]$gui_max_heap
    [Nullable[int]]$timeout_sec
    [string]$extra_vmargs
    [string]$vrunner_path
    [hashtable]$extra = @{}
}

class EdtGitConfig {
    [string]$remote = 'origin'
    [string]$branch_prefix = 'feature/'
    [hashtable]$extra = @{}
}

class EdtMcpConfig {
    [string]$port_range
    [hashtable]$extra = @{}
}

class EdtProjectDef {
    [string]$name
    [string]$repo
    [string]$ref_branch = 'pre-prod'
    [string]$cf_project = 'src/cf'
    [string[]]$extensions = @()
    [hashtable]$extra = @{}
}

class EdtConfig {
    [int]$version = 3
    [EdtPathsConfig]$paths = [EdtPathsConfig]::new()
    [EdtToolConfig]$edt = [EdtToolConfig]::new()
    [EdtGitConfig]$git = [EdtGitConfig]::new()
    [EdtMcpConfig]$mcp = [EdtMcpConfig]::new()
    [hashtable]$projects = @{}
    [hashtable]$extra = @{}
}

class EdtContext {
    [string]$ProjectName
    [EdtProjectDef]$Project
    [string]$WorktreePath
    [string]$WorktreeName
    [string]$Branch
    [string]$WorkspaceDir
    [string]$ReferenceDir
    [string]$CloneDir
    [bool]$IsClone
    [bool]$IsReference
    [string]$CfProject
    [string[]]$Extensions = @()
    [EdtConfig]$Config
}

class EdtWorktreeInfo {
    [string]$Path
    [string]$Head
    [string]$Branch
    [bool]$IsBare
    [bool]$IsDetached
    [bool]$IsLocked
    [bool]$IsPrunable
}

class EdtWorkspaceStatus {
    [string]$ProjectName
    [string]$WorktreeName
    [string]$Branch
    [string]$WorktreePath
    [string]$WorkspaceDir
    [string]$SourcePath
    [bool]$Exists
    [int[]]$RunningPids = @()
    [Nullable[int]]$McpPort
    [bool]$ReferenceReady
    [string]$ReferenceCommit
    [string]$ReferenceAge
}

class EdtMcpEndpoint {
    [string]$Project
    [string]$Worktree
    [string]$Branch
    [string]$WorkspaceDir
    [Nullable[int]]$Port
    [string]$Url
    [bool]$IsRunning
    [bool]$IsListening
    [Nullable[int]]$Pid
}

class EdtDoctorItem {
    [string]$Name
    [EdtDoctorStatus]$Status
    [string]$Detail
    [string]$Hint
}

class EdtFlagDef {
    [string]$Name
    [string[]]$Aliases = @()
    [EdtFlagKind]$Kind = [EdtFlagKind]::Switch
    [string]$Description = ''

    EdtFlagDef() {}
    EdtFlagDef([string]$name, [string[]]$aliases, [EdtFlagKind]$kind, [string]$description) {
        $this.Name = $name
        $this.Aliases = $aliases
        $this.Kind = $kind
        $this.Description = $description
    }
}

class EdtCommandDef {
    [string]$Name
    [string[]]$Path = @()
    [string[]]$Aliases = @()
    [string]$Usage = ''
    [string]$Summary = ''
    [EdtFlagDef[]]$Flags = @()
    [string]$Handler = ''
    [bool]$SupportsJson = $false
    [string]$Completer = ''
    [bool]$Passthrough = $false
}
