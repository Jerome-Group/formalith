use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    env, fs,
    io::{self, Read},
    path::Path,
};
use tantivy::{
    Index, IndexWriter, TantivyDocument,
    collector::TopDocs,
    doc,
    query::QueryParser,
    schema::{STORED, Schema, TEXT, Value},
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

#[derive(Deserialize)]
struct Passage<'a> {
    #[serde(borrow)]
    title: std::borrow::Cow<'a, str>,
    #[serde(borrow)]
    text: std::borrow::Cow<'a, str>,
}

#[derive(Deserialize)]
struct Batch<'a> {
    #[serde(borrow)]
    passages: Vec<Passage<'a>>,
}

#[derive(Serialize)]
struct Hit {
    position: u64,
    score: f32,
}

#[derive(Serialize)]
struct Response {
    generation: String,
    count: u64,
    hits: Vec<Hit>,
}

fn schema() -> Schema {
    let mut fields = Schema::builder();
    fields.add_u64_field("position", STORED);
    fields.add_text_field("title", TEXT);
    fields.add_text_field("body", TEXT);
    fields.build()
}

fn build(folder: &Path, bytes: &[u8]) -> Result<u64> {
    let records = serde_json::from_slice::<Batch>(bytes)?.passages;
    let generation = format!("{:x}", Sha256::digest(bytes));
    let fields = schema();
    let title = fields.get_field("title")?;
    let text = fields.get_field("body")?;
    let position = fields.get_field("position")?;
    let index = Index::create_in_dir(folder, fields)?;
    let mut writer: IndexWriter = index.writer_with_num_threads(1, 24_000_000)?;
    for (n, row) in records.iter().enumerate() {
        writer.add_document(doc!(
            position => n as u64,
            title => row.title.as_ref(),
            text => row.text.as_ref()
        ))?;
    }
    let mut commit = writer.prepare_commit()?;
    commit.set_payload(&generation);
    commit.commit()?;
    writer.wait_merging_threads()?;
    let count = verified(folder, &generation)?
        .reader()?
        .searcher()
        .num_docs();
    if count != records.len() as u64 {
        return Err("incomplete index".into());
    }
    fs::write(folder.join("input.json"), bytes)?;
    Ok(count)
}

fn verified(folder: &Path, generation: &str) -> Result<Index> {
    let index = Index::open_in_dir(folder)?;
    if index.schema() != schema() {
        return Err("incompatible schema".into());
    }
    if index.load_metas()?.payload.as_deref() != Some(generation)
        || !index.validate_checksum()?.is_empty()
    {
        return Err("stale or damaged passage index".into());
    }
    Ok(index)
}

fn query(folder: &Path, generation: &str, input: &str) -> Result<(u64, Vec<Hit>)> {
    let index = verified(folder, generation)?;
    let searcher = index.reader()?.searcher();
    let fields = index.schema();
    let title = fields.get_field("title")?;
    let position = fields.get_field("position")?;
    let mut parser = QueryParser::for_index(&index, vec![title, fields.get_field("body")?]);
    parser.set_conjunction_by_default();
    parser.set_field_boost(title, 3.0);
    let parsed = parser.parse_query(input)?;
    let mut hits = Vec::new();
    for (score, address) in searcher.search(&parsed, &TopDocs::with_limit(100).order_by_score())? {
        let row: TantivyDocument = searcher.doc(address)?;
        hits.push(Hit {
            position: row
                .get_first(position)
                .and_then(|v| v.as_u64())
                .ok_or("missing anchor")?,
            score,
        });
    }
    Ok((searcher.num_docs(), hits))
}

fn run() -> Result<Response> {
    let mut args = env::args().skip(1);
    let operation = args.next().ok_or("expected index or query")?;
    let cache = args.next().ok_or("expected cache directory")?;
    let root = Path::new(&cache);
    let generation = args.next().ok_or("expected generation")?;
    if generation.len() != 64 || !generation.bytes().all(|c| c.is_ascii_hexdigit()) {
        return Err("invalid generation".into());
    }
    let folder = root.join(&generation);
    let mut bytes = Vec::new();
    let limit = if operation == "index" {
        512 << 20
    } else {
        8192
    };
    io::stdin().take(limit + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        return Err("input exceeds search budget".into());
    }
    let (count, hits) = match operation.as_str() {
        "index" => {
            if format!("{:x}", Sha256::digest(&bytes)) != generation {
                return Err("changed index inputs".into());
            }
            fs::create_dir_all(root)?;
            let stage = tempfile::Builder::new()
                .prefix(".building-")
                .tempdir_in(root)?;
            let count = build(stage.path(), &bytes)?;
            if let Err(err) = fs::rename(stage.path(), &folder)
                && (!folder.is_dir()
                    || verified(&folder, &generation)?
                        .reader()?
                        .searcher()
                        .num_docs()
                        != count)
            {
                return Err(err.into());
            }
            (count, vec![])
        }
        "query" => query(&folder, &generation, std::str::from_utf8(&bytes)?)?,
        _ => return Err("expected index or query".into()),
    };
    Ok(Response {
        generation,
        count,
        hits,
    })
}

fn main() {
    match run() {
        Ok(reply) => println!("{}", serde_json::to_string(&reply).unwrap()),
        Err(err) => {
            eprintln!("{err}");
            let syntax = err.is::<tantivy::query::QueryParserError>();
            std::process::exit(if syntax { 64 } else { 1 });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn returns_input_ordinals_for_exact_passages() -> Result<()> {
        let temp = tempfile::tempdir()?;
        let source = br#"{"passages":[{"title":"Groups","text":"a normal subgroup"},{"title":"Rings","text":"normal forms"},{"title":"Lectures","text":"a subgroup need not be normal"}]}"#;
        let hash = format!("{:x}", Sha256::digest(source));
        assert_eq!(build(temp.path(), source)?, 3);
        let (_, hits) = query(temp.path(), &hash, "\"normal subgroup\"")?;
        assert!(query(temp.path(), "retired", "normal").is_err());
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].position, 0);
        assert_eq!(query(temp.path(), &hash, "subgroup normal")?.1.len(), 2);
        Ok(())
    }
}
