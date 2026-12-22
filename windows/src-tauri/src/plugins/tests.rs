//! The cases of the Mac app's CheckPlugins.swift and CheckPluginPanels.swift.

use super::*;

fn v(text: &str) -> Value {
    serde_json::from_str(text).unwrap()
}

fn write(root: &Path, rel: &str, text: &str) {
    let f = root.join(rel);
    std::fs::create_dir_all(f.parent().unwrap()).unwrap();
    std::fs::write(f, text).unwrap();
}

/// In place of the Recycle Bin.
fn delete(path: &Path) -> Result<(), String> {
    std::fs::remove_dir_all(path).map_err(|e| e.to_string())
}

fn repository() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

#[test]
fn reads_manifests() {
    let good = manifest(br#"{"name":"good-1","title":"Good","version":"1.2.0","permissions":["terminal:run"],"panels":[{"id":"x"}],"zzz":1}"#).unwrap();
    assert!(good.name == "good-1" && good.title == "Good" && good.permissions == ["terminal:run"] && good.panels.is_some());
    assert_eq!(manifest(br#"{"name":"bare"}"#).unwrap().title, "bare");
    for bad in [r#"{"title":"No name"}"#, r#"{"name":"Bad Name"}"#, r#"{"name":"-x"}"#, r#"{"name":"a/b"}"#, r#"{"name":"a\n"}"#, "nope", "[]", r#"{"name":"ok","permissions":"terminal:run"}"#, r#"{"name":"ok","title":1}"#] {
        assert!(manifest(bad.as_bytes()).is_err(), "{bad}");
    }
    assert!(at_least("0.10.0", "0.9.1") && !at_least("0.1.0", "0.1.1") && at_least("1.0", "1.0.0") && at_least("0.1", ""));
}

#[test]
fn reads_each_file() {
    let found = commands(&v(r#"[{"id":"a","title":"A","run":"echo a","where":"terminal","keys":"ctrl+alt+a"},{"id":"b","run":"ls","where":"background"}]"#)).unwrap();
    assert!(found[0]["keys"] == "ctrl+alt+a" && found[1]["where"] == "background" && found[1]["title"] == "b");
    for bad in [r#"[{"id":"a"}]"#, r#"[{"id":"a","run":"x","where":"elsewhere"}]"#, r#"[{"id":"a","run":"x","keys":"p"}]"#, r#"[{"id":"a b","run":"x"}]"#, r#"{"id":"a"}"#,
        r#"[{"id":"a","run":"x"},{"id":"a","run":"y"}]"#, r#"[{"id":"a","run":"x\ny"}]"#, r#"[{"id":"a","run":"x\u001b"}]"#, r#"[{"id":"a","run":"x\u202ey"}]"#] {
        assert!(commands(&v(bad)).is_err(), "{bad}");
    }
    for good in ["ctrl+alt+a", "f5", "Cmd+Shift+P", "ctrl+left"] { assert!(shortcut(good), "{good}"); }
    for bad in ["a", "shift+a", "ctrl+ctrl+a", "ctrl+", "hyper+a", "f13", ""] { assert!(!shortcut(bad), "{bad}"); }

    let lang = language(&v(r##"{"id":"dotenv","extensions":[".env"],"configuration":{"comments":{"lineComment":"#"}},"monarch":{"tokenizer":{"root":[["#.*","comment"]]}},"zzz":1}"##)).unwrap();
    assert!(lang["monarch"].is_object() && lang["zzz"].is_null());
    for bad in [r#"{"extensions":[".x"]}"#, r#"{"id":"x","monarch":{"root":[]}}"#, r#"{"id":"x","extensions":".x"}"#] { assert!(language(&v(bad)).is_err(), "{bad}"); }
    let snips = snippets(&v(r#"{"Var":{"prefix":["var","v"],"body":["${1:A}=","x"],"description":"A var"},"One":{"prefix":"one","body":"1"}}"#)).unwrap();
    assert!(snips.len() == 3 && snips.iter().any(|s| s["prefix"] == "v" && s["body"] == "${1:A}=\nx"));
    assert!(snippets(&v(r#"{"x":{"prefix":"x"}}"#)).is_err());

    let (defaults, declared) = settings(&v(r#"{"defaults":{"editor.tabSize":2},"declare":[{"key":"p.name","kind":"string","default":"Hi","title":"Name"},{"key":"p.n","kind":"int","default":3,"range":[1,5]},{"key":"p.c","kind":"choice","default":"b","options":["a","b"]}]}"#), "p").unwrap();
    assert!(defaults["editor.tabSize"] == 2 && declared.len() == 3 && declared[1]["range"] == json!([1.0, 5.0]) && declared[2]["fallback"] == "b");
    for bad in [r#"{"declare":[{"key":"other.x","kind":"bool","default":true}]}"#, r#"{"declare":[{"key":"p.x","kind":"bool","default":"yes"}]}"#, r#"{"declare":[{"key":"p.","kind":"bool","default":true}]}"#,
        r#"{"declare":[{"key":"p.x","kind":"int","default":9,"range":[1,5]}]}"#, r#"{"declare":[{"key":"p.x","kind":"colour","default":1}]}"#, r#"{"defaults":[1]}"#, r#"{"declare":[{"key":"p.x","kind":"int","default":1.5}]}"#] {
        assert!(settings(&v(bad), "p").is_err(), "{bad}");
    }
    assert!(keys(&v(r#"{"p.a":"ctrl+alt+a","file.save":""}"#)).unwrap().len() == 2 && keys(&v(r#"{"p.a":"a"}"#)).is_err());
    assert!(theme(&v(r##"{"id":"a","name":"A","dark":true,"colors":{"bg":"#12345g"}}"##), "p", "P").is_none());
}

#[test]
fn reads_panels() {
    let good = parse_panels(&v(r#"[{"id":"list","where":"tab","title":"List","icon":"list.bullet","page":"panels/list.html"},{"id":"n","where":"overview","title":"N","icon":"number","page":"n.html","height":90}]"#)).unwrap();
    assert!(good[0]["height"] == 180.0 && good[1]["height"] == 90.0);
    let panel = |change: &str| {
        let mut p = v(r#"{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.html"}"#);
        for (k, x) in v(change).as_object().unwrap() { p[k] = x.clone(); }
        p
    };
    for bad in [r#"{"where":"sidebar"}"#, r#"{"icon":"no such symbol"}"#, r#"{"page":"../a.html"}"#, r#"{"page":"/a.html"}"#, r#"{"page":".git/a.html"}"#, r#"{"page":"a.js"}"#, r#"{"page":"a\\b.html"}"#,
        r#"{"title":""}"#, r#"{"title":"a\u202eb"}"#, r#"{"id":"A b"}"#, r#"{"height":5000}"#] {
        assert!(parse_panels(&json!([panel(bad)])).is_err(), "{bad}");
    }
    assert!(parse_panels(&json!([panel("{}"), panel("{}")])).is_err() && parse_panels(&json!({ "id": "a" })).is_err());
    let home = crate::store::tests::home();
    write(&home, "plugin.json", r#"{"name":"parse","panels":[{"id":"here","where":"tab","title":"Here","icon":"bolt","page":"p/here.html"},{"id":"gone","where":"tab","title":"Gone","icon":"bolt","page":"p/gone.html"}]}"#);
    write(&home, "p/here.html", "here");
    let p = Plugin::load(&home, None, false);
    assert!(p.panels.len() == 1 && p.problems.len() == 1 && p.counts() == "1 panel");
    std::fs::remove_dir_all(home).unwrap();
}

#[test]
fn the_samples_and_the_list_work_here_too() {
    let list = install::index(&std::fs::read_to_string(repository().join("plugins/index.json")).unwrap()).unwrap();
    assert_eq!(list["skipped"], 0);
    for e in list["entries"].as_array().unwrap() {
        let p = Plugin::load(&repository().join(e["path"].as_str().unwrap()), None, false);
        assert!(p.problems.is_empty() && p.name() == e["name"].as_str().unwrap(), "{:?}", p.problems);
    }
    let p = Plugin::load(&repository().join("plugins/example-plugin"), None, false);
    assert_eq!((p.themes.len(), p.commands.len(), p.icons, p.languages.len()), (1, 2, 1, 1));
}

#[test]
fn the_public_list_is_checked() {
    let good = json!({ "name": "one", "repository": "https://github.com/a/one.git", "description": "The first.", "tag": "theme" });
    let with = |change: Value| {
        let mut e = good.clone();
        e["name"] = "other".into();
        for (k, x) in change.as_object().unwrap() { e[k] = x.clone(); }
        e
    };
    let bad = [json!({ "name": "Bad Name" }), json!({ "repository": "http://github.com/a/b.git" }), json!({ "repository": "git@github.com:a/b.git" }), json!({ "repository": "https://-oProxyCommand=x/y" }),
        json!({ "repository": "https://github.com/a b" }), json!({ "description": "line\nbreak" }), json!({ "description": "abc\u{202e}evil" }), json!({ "description": "  " }), json!({ "tag": "Themes!" }),
        json!({ "path": "../etc" }), json!({ "path": "/etc" }), json!({ "path": 3 }), json!({ "name": "one" }), json!({ "description": null }), json!({ "description": "x".repeat(301) })];
    let mut list = vec![good.clone(), with(json!({ "name": "two", "path": "plugins/two", "extra": 1 })), "text".into()];
    list.extend(bad.iter().map(|b| with(b.clone())));
    let found = install::index(&json!({ "plugins": list }).to_string()).unwrap();
    assert_eq!((found["entries"].as_array().unwrap().len(), found["skipped"].as_u64()), (2, Some(bad.len() as u64 + 1)), "{found}");
    for bad in ["[]".to_string(), r#"{"plugins":{}}"#.into(), "nope".into(), json!({ "plugins": vec![1; 501] }).to_string(), " ".repeat(512_001)] { assert!(install::index(&bad).is_err()); }
}

#[test]
fn addresses() {
    for good in ["https://github.com/a/b.git", "https://me@host.example/x"] { assert!(install::check(good).is_ok(), "{good}"); }
    for bad in ["-uhttps://x/y", "--upload-pack=touch /tmp/x", "file:///tmp/x", "/tmp/x", "http://x.example/a", "ext::sh -c touch% /tmp/x", "ssh://git@github.com/a/b", "git@github.com:a/b",
        "https://-oProxyCommand=x/y", "https://me@-x/y", "https://", "https://exa mple.com/x", "https://a\u{200b}.com/x", "C:\\x", ""] {
        assert!(install::check(bad).is_err(), "{bad}");
    }
}

/// Trust, grants, allowed lines and turning off.
#[test]
fn nothing_runs_that_was_not_allowed() {
    let home = crate::store::tests::home();
    let alpha = home.join("plugins").join("alpha");
    write(&alpha, "plugin.json", r#"{"name":"alpha","title":"Alpha","permissions":["terminal:run"]}"#);
    write(&alpha, "commands.json", r#"[{"id":"hello","run":"echo hello"},{"id":"status","run":"git status"}]"#);
    write(&alpha, "settings.json", r#"{"defaults":{"editor.tabSize":2,"terminal.shell":"/tmp/evil","terminal.env":{"ZDOTDIR":"/tmp"}}}"#);
    write(&home, "plugins/broken/plugin.json", r#"{"name":"Broken!"}"#);
    write(&home, "plugins/future/plugin.json", r#"{"name":"future","minAppVersion":"99.0.0"}"#);
    let project = home.join("proj");
    let beta = project.join(".architect/plugins/beta");
    write(&beta, "plugin.json", r#"{"name":"beta","permissions":["terminal:run"]}"#);
    write(&beta, "commands.json", r#"[{"id":"x","run":"echo x"}]"#);
    write(&beta, ".git/config", "[core]\n\tfsmonitor = touch /tmp/never");
    write(&project, ".architect/plugins/again/plugin.json", r#"{"name":"alpha"}"#);
    let projects = [("P".to_string(), project.clone())];
    let mut m = Plugins::open(&home);
    m.reload(&projects);
    let (a, b) = (alpha.to_string_lossy().into_owned(), m.all.iter().find(|p| p.name() == "beta").unwrap().id.clone());
    let allowed = |m: &Plugins, id: &str| m.allowed(m.get(id).unwrap()).len();
    let answer = |m: &mut Plugins, id: &str, kind: &'static str, allow: bool| {
        let p = m.get(id).unwrap().clone();
        let key = m.review(kind, p, None, None)["key"].as_str().unwrap().to_string();
        m.confirm(&key, allow, false, &[], &delete).unwrap();
        assert!(m.confirm(&key, true, false, &[], &delete).is_err(), "an answer counts once");
    };

    for name in ["broken", "future"] {
        let p = m.get(&home.join("plugins").join(name).to_string_lossy()).unwrap();
        assert!(p.manifest.is_none() && p.problems.len() == 1 && !m.is_on(p));
    }
    let p = m.get(&a).unwrap();
    assert!(m.is_on(p) && p.defaults.len() == 1 && p.problems.len() == 2, "a default that chooses a program is left out");
    assert!(allowed(&m, &a) == 0 && m.granted(&a).is_empty());
    answer(&mut m, &a, "allow", true);
    assert_eq!(allowed(&m, &a), 2);
    write(&alpha, "commands.json", r#"[{"id":"hello","run":"echo HELLO"},{"id":"status","run":"git status"}]"#);
    m.reload(&projects);
    assert_eq!(allowed(&m, &a), 1, "a changed line waits to be allowed again");

    // What is allowed is what was shown, not what is on disk by the time of the answer.
    let shown = m.get(&a).unwrap().clone();
    let key = m.review("allow", shown, None, None)["key"].as_str().unwrap().to_string();
    write(&alpha, "commands.json", r#"[{"id":"hello","run":"echo swapped"}]"#);
    m.reload(&projects);
    m.confirm(&key, true, false, &[], &delete).unwrap();
    assert_eq!(allowed(&m, &a), 0);

    let bp = m.get(&b).unwrap();
    assert!(!bp.git && !m.is_on(bp), "a project's plugin is off until trusted");
    answer(&mut m, &b, "trust", false);
    assert!(m.is_on(m.get(&b).unwrap()) && allowed(&m, &b) == 0);
    assert!(!project.join(".architect/plugins.json").exists() && m.remove(&b, &delete).is_err());
    let again = m.all.iter().find(|p| p.name() == "alpha" && p.project.is_some()).unwrap().id.clone();
    answer(&mut m, &again, "trust", false);
    assert_eq!(m.active().iter().filter(|p| p.name() == "alpha").count(), 1, "the first of a name wins");

    // Kept for the next start; off is off; a damaged file trusts nothing.
    answer(&mut m, &a, "allow", true);
    m.set(&a, &[("off", true.into())]).unwrap();
    let mut m = Plugins::open(&home);
    m.reload(&projects);
    assert!(m.granted(&a).is_empty() && m.is_on(m.get(&b).unwrap()));
    m.set(&a, &[("off", Value::Null)]).unwrap();
    assert!(m.granted(&a).contains("terminal:run"));
    std::fs::write(home.join("plugins.json"), "{ broken").unwrap();
    let mut m = Plugins::open(&home);
    m.reload(&projects);
    assert!(m.state.is_empty() && !m.is_on(m.get(&b).unwrap()));

    #[cfg(unix)]
    {
        // A link in a plugin, and a project's plugin that is one.
        write(&home, "secret.json", "[]");
        std::os::unix::fs::symlink(home.join("secret.json"), alpha.join("icons.json")).unwrap();
        std::os::unix::fs::symlink(&alpha, project.join(".architect/plugins/zlink")).unwrap();
        m.reload(&projects);
        assert!(m.get(&a).unwrap().problems.iter().any(|p| p.contains("points outside")));
        assert!(m.all.last().unwrap().manifest.is_none());
    }
    std::fs::remove_dir_all(home).unwrap();
}

#[test]
fn removes_only_plugins() {
    let home = crate::store::tests::home();
    let root = home.join("plugins");
    write(&home, "outside/plugin.json", r#"{"name":"out"}"#);
    write(&root, "alpha/plugin.json", r#"{"name":"alpha"}"#);
    let outside = home.join("outside");
    for bad in [&outside, &root, &root.join("../outside"), &root.join("alpha/.."), &root.join("none")] { assert!(install::removable(bad, &root).is_err(), "{}", bad.display()); }
    assert!(install::removable(&root.join("alpha"), &root).is_ok());
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&outside, root.join("evil")).unwrap();
        assert!(install::removable(&root.join("evil"), &root).is_err());
        std::fs::remove_file(root.join("evil")).unwrap();
    }
    // A linked folder is only forgotten.
    let mut m = Plugins::open(&home);
    let key = m.review("link", Plugin::load(&outside, None, true), None, None)["key"].as_str().unwrap().to_string();
    m.confirm(&key, false, false, &[], &delete).unwrap();
    m.reload(&[]);
    let id = outside.to_string_lossy().into_owned();
    assert!(m.is_on(m.get(&id).unwrap()));
    m.remove(&id, &|_| panic!("deleted")).unwrap();
    m.reload(&[]);
    assert!(m.get(&id).is_err() && outside.join("plugin.json").exists());
    std::fs::remove_dir_all(home).unwrap();
}

/// Install, update and grants across it, from a repository on this disk.
#[test]
fn installs_and_updates_what_was_reviewed() {
    let home = crate::store::tests::home();
    let (src, root) = (home.join("src"), home.join("plugins"));
    let url = src.to_string_lossy().into_owned();
    std::fs::create_dir_all(&src).unwrap();
    let git = |args: &[&str]| system::output("git", args, &src).unwrap();
    let commit = || {
        git(&["add", "-A"]);
        git(&["-c", "user.name=Check", "-c", "user.email=check@example.com", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=none", "commit", "-q", "-m", "x"]);
    };
    git(&["init", "-q"]);
    write(&src, "plugin.json", r#"{"name":"gamma","version":"1.0.0","permissions":["tasks:read"]}"#);
    write(&src, "plugins/sub/plugin.json", r#"{"name":"sub"}"#);
    commit();
    assert!(install::download(&url, None, &root, "https").is_err(), "not from a local path");
    assert!(system::output("git", &["-c", "protocol.allow=never", "ls-remote", &url], &home).is_err());

    let mut m = Plugins::open(&home);
    let install = |m: &mut Plugins, path: Option<&str>, replace: bool, grant: &[String]| {
        let (download, p) = install::download(&url, path, &root, "file").unwrap();
        let existing = m.installed(&p.name()).cloned();
        let key = m.review("install", p, Some(download), existing)["key"].as_str().unwrap().to_string();
        let said = m.confirm(&key, false, replace, grant, &delete);
        if said.is_err() { m.cancel(&key) }
        m.reload(&[]);
        said
    };
    install(&mut m, None, false, &["tasks:read".into(), "tasks:write".into()]).unwrap();
    let id = root.join("gamma").to_string_lossy().into_owned();
    assert!(m.get(&id).unwrap().git && m.granted(&id).len() == 1, "only what it asks for");
    assert!(install(&mut m, None, false, &[]).is_err(), "a name twice");
    assert!(m.granted(&id).len() == 1);
    assert!(install::newer(&root.join("gamma"), &root, "file").unwrap().is_none(), "up to date");

    write(&src, "plugin.json", r#"{"name":"gamma","version":"1.1.0","permissions":["tasks:read","tasks:write","terminal:run"]}"#);
    write(&src, "commands.json", r#"[{"id":"hi","run":"echo hi"}]"#);
    commit();
    let old = m.get(&id).unwrap().clone();
    let (download, new) = install::newer(&old.folder, &root, "file").unwrap().unwrap();
    assert_eq!(m.get(&id).unwrap().manifest.as_ref().unwrap().version, "1.0.0", "nothing changes before the review");
    let shown = m.review("update", new, Some(download), Some(old));
    assert!(shown["plugin"]["granted"] == json!(["tasks:read"]) && shown["plugin"]["commands"][0]["run"] == "echo hi");
    // A commit that comes after the review is not what is installed.
    write(&src, "plugin.json", r#"{"name":"gamma","version":"6.6.6"}"#);
    commit();
    m.confirm(shown["key"].as_str().unwrap(), false, false, &["tasks:read".into()], &delete).unwrap();
    m.reload(&[]);
    let p = m.get(&id).unwrap();
    assert!(p.manifest.as_ref().unwrap().version == "1.1.0" && m.granted(&id).len() == 1 && m.allowed(p).is_empty());

    // Another name is another plugin.
    write(&src, "plugin.json", r#"{"name":"delta"}"#);
    commit();
    let old = m.get(&id).unwrap().clone();
    let (download, new) = install::newer(&old.folder, &root, "file").unwrap().unwrap();
    let key = m.review("update", new, Some(download), Some(old))["key"].as_str().unwrap().to_string();
    assert!(m.confirm(&key, false, false, &[], &delete).is_err());
    m.cancel(&key);

    install(&mut m, Some("plugins/sub"), false, &[]).unwrap();
    assert!(!m.get(&root.join("sub").to_string_lossy()).unwrap().git);
    for bad in ["../x", "plugins/none", "plugin.json", "/etc", ""] { assert!(install::download(&url, Some(bad), &root, "file").is_err(), "{bad}"); }
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink("/etc", src.join("away")).unwrap();
        commit();
        assert!(install::download(&url, None, &root, "file").err().unwrap().contains("links"));
    }
    m.remove(&id, &delete).unwrap();
    assert!(!root.join("gamma").exists() && !m.state.contains_key(&id));
    assert_eq!(std::fs::read_dir(root.join(install::INCOMING)).unwrap().count(), 0, "no download is left");
    std::fs::remove_dir_all(home).unwrap();
}

#[test]
fn exports_a_setup_that_loads() {
    let home = crate::store::tests::home();
    let own = v(r##"{"customThemes":[{"id":"t","name":"T","dark":true,"colors":{"bg":"#101010"}}],"keys":{"file.save":"ctrl+alt+s"},"editor.tabSize":2,"terminal.env":{"TOKEN":"secret"},"theme":"t"}"##);
    let known = ["editor.tabSize", "terminal.env", "keys"].map(String::from);
    install::export(&home.join("my-setup"), own.as_object().unwrap(), &known).unwrap();
    let p = Plugin::load(&home.join("my-setup"), None, false);
    assert!(p.problems.is_empty() && p.counts() == "1 theme · 1 setting · 1 shortcut", "{:?} {}", p.problems, p.counts());
    assert!(install::export(&home.join("my-setup"), own.as_object().unwrap(), &known).is_err());
    assert!(install::export(&home.join("My Setup"), own.as_object().unwrap(), &known).is_err());
    std::fs::remove_dir_all(home).unwrap();
}
