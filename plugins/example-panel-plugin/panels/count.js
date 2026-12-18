// The number of open tasks (tasks:read), kept up to date by the taskChanged event.
async function count() {
  try {
    const tasks = await architect.tasks.list();
    const open = tasks.filter((t) => t.status !== 'done' && t.status !== 'canceled');
    document.getElementById('count').textContent = open.length;
    document.getElementById('detail').textContent = `open of ${tasks.length} · ${tasks.filter((t) => t.status === 'dev').length} in dev`;
  } catch (e) {
    document.getElementById('count').textContent = '–';
    document.getElementById('detail').textContent = e.message;
  }
}
architect.on('taskChanged', count);
count();
