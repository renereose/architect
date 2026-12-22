/** What the command palette lists and the shortcuts run. */
export interface Command {
  /** As in the Mac app's Commands.swift, such as "code.quickOpen". */
  id: string;
  title: string;
  /** Such as "ctrl+shift+f". */
  keys?: string;
  /** Whether it can run now. */
  when?(): boolean;
  run(): unknown;
}
export const commands: Command[] = [];
export const addCommands = (...more: Command[]) => void commands.push(...more);
