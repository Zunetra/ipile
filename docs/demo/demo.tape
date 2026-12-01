# The README demo. Regenerate with the "Demo" workflow, or locally:
#   docker run --rm -v "$PWD":/vhs ipile-vhs docs/demo/demo.tape
# Everything runs in a throwaway HOME built by setup.sh.

Output docs/demo/demo.gif

Set Shell bash
Set FontSize 15
Set Width 1150
Set Height 720
Set Padding 20
Set Theme "Catppuccin Mocha"
Set TypingSpeed 35ms

Hide
Type "source docs/demo/setup.sh && clear" Enter
Sleep 4s
Show

Type "ipile git keys" Sleep 400ms Enter
Sleep 5s

Type "clear" Enter
Type "# A repo inside ~/Projects/work commits as work, with no hook" Enter
Type "git -C Projects/work/api config user.email" Sleep 400ms Enter
Sleep 2s

Type "ipile git default work --dry-run | tail -12" Sleep 400ms Enter
Sleep 5s

Type "clear" Enter
Type "ipile doctor | sed -n '/Default account/,/Hooks/p'" Sleep 400ms Enter
Sleep 5s
