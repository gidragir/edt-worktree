# ==============================================================================
# Типизированные исключения EdtWorktree v5.0
# Код возврата CLI определяется по типу исключения, не по тексту сообщения.
# ==============================================================================

class EdtUsageException : System.Exception {
    [int]$ExitCode = 2

    EdtUsageException([string]$message) : base($message) {}
    EdtUsageException([string]$message, [System.Exception]$inner) : base($message, $inner) {}
}

class EdtGitException : System.Exception {
    [int]$ExitCode = 1
    [int]$GitExitCode = -1
    [string]$GitArgs = ''
    [string]$Output = ''

    EdtGitException([string]$message) : base($message) {}
    EdtGitException([string]$message, [int]$gitExitCode, [string]$gitArgs, [string]$output) : base($message) {
        $this.GitExitCode = $gitExitCode
        $this.GitArgs = $gitArgs
        $this.Output = $output
    }
    EdtGitException([string]$message, [System.Exception]$inner) : base($message, $inner) {}
}

class EdtLockException : System.Exception {
    [int]$ExitCode = 1
    [string]$LockPath = ''

    EdtLockException([string]$message) : base($message) {}
    EdtLockException([string]$message, [string]$lockPath) : base($message) {
        $this.LockPath = $lockPath
    }
    EdtLockException([string]$message, [System.Exception]$inner) : base($message, $inner) {}
}

class EdtProcessException : System.Exception {
    [int]$ExitCode = 1
    [string]$ProcessName = ''
    [int]$ProcessExitCode = -1

    EdtProcessException([string]$message) : base($message) {}
    EdtProcessException([string]$message, [string]$processName, [int]$processExitCode) : base($message) {
        $this.ProcessName = $processName
        $this.ProcessExitCode = $processExitCode
    }
    EdtProcessException([string]$message, [System.Exception]$inner) : base($message, $inner) {}
}
