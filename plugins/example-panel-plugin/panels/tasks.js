// Lists the project's tasks (tasks:read), adds one (tasks:write) and marks one done (tasks:write).
// Everything goes through window.architect; the page has no network and no other way out.
const list = document.getElementById('list');
const problem = document.getElementById('problem');

function show(error) {
  problem.hidden = !error;
  problem.textContent = error ? String(error.message || error) : '';
}

async function refresh() {
  try {
    const tasks = await architect.tasks.list();
    list.replaceChildren(...tasks.map(row));
    if (tasks.length === 0) list.innerHTML = '<li class="muted">No tasks yet.</li>';
    show(null);
  } catch (e) { show(e); }
}

function row(task) {
  const li = document.createElement('li');
  const closed = task.status === 'done' || task.status === 'canceled';
  if (closed) li.className = 'closed';
  const id = document.createElement('span'); id.className = 'id'; id.textContent = task.id;
  const title = document.createElement('span'); title.className = 'title'; title.textContent = task.title;
  const status = document.createElement('span'); status.className = 'status'; status.textContent = task.status;
  li.append(id, title, status);
  if (!closed) {
    const done = document.createElement('button');
    done.textContent = 'Done';
    done.onclick = () => architect.tasks.setStatus(task.id, 'done').catch(show);
    li.append(done);
  }
  return li;
}

document.getElementById('add').addEventListener('submit', async (event) => {
  event.preventDefault();
  const input = document.getElementById('title');
  if (!input.value.trim()) return;
  try {
    await architect.tasks.add({ title: input.value, status: 'backlog' });
    input.value = '';
  } catch (e) { show(e); }
});

architect.project().then((p) => { document.getElementById('heading').textContent = 'Tasks of ' + p.name; });
architect.on('taskChanged', refresh);  // also after this page's own changes
refresh();
