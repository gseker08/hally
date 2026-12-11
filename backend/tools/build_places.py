"""Builds backend/src/Hally.Api/Features/Activities/Data/places.tsv.gz, the city list behind the weather city search.

Source data is GeoNames (https://www.geonames.org, CC BY 4.0), taken from two packaged copies:
  * geonamescache (pip download geonamescache): data/cities15000.json, data/cities5000.json, data/countries.json
    - names, alternate names, population, coordinates, country
  * reverse_geocoder (pip download reverse_geocoder --no-binary :all:): rg_cities1000.csv - the region (admin1) name

Every country's towns of 15 000+ people, and Türkiye's of 5 000+. Run:
  python3 -I build_places.py <geonamescache data dir> <rg_cities1000.csv> <output .tsv.gz>
Line format: name, region, country code, lat, lon, population, alternate names joined by '|'. A first block of
lines "#C<TAB>code<TAB>name" holds the country names.
"""
import csv
import gzip
import json
import re
import sys
import unicodedata

TR_REGIONS = {
    'Adiyaman': 'Adıyaman', 'Agri': 'Ağrı', 'Aydin': 'Aydın', 'Balikesir': 'Balıkesir', 'Bartin': 'Bartın',
    'Bingoel': 'Bingöl', 'Canakkale': 'Çanakkale', 'Cankiri': 'Çankırı', 'Corum': 'Çorum', 'Diyarbakir': 'Diyarbakır',
    'Duzce': 'Düzce', 'Elazig': 'Elazığ', 'Eskisehir': 'Eskişehir', 'Gumushane': 'Gümüşhane', 'Igdir': 'Iğdır',
    'Istanbul': 'İstanbul', 'Izmir': 'İzmir', 'Kahramanmaras': 'Kahramanmaraş', 'Karabuk': 'Karabük',
    'Kirikkale': 'Kırıkkale', 'Kirklareli': 'Kırklareli', 'Kirsehir': 'Kırşehir', 'Kuetahya': 'Kütahya',
    'Mugla': 'Muğla', 'Mus': 'Muş', 'Nevsehir': 'Nevşehir', 'Nigde': 'Niğde', 'Sanliurfa': 'Şanlıurfa',
    'Sirnak': 'Şırnak', 'Tekirdag': 'Tekirdağ', 'Usak': 'Uşak',
}
TURKISH_LETTERS = set('çÇğĞıİöÖşŞüÜ')


def fold(s):
    s = s.replace('İ', 'i').replace('ı', 'i').lower()
    s = unicodedata.normalize('NFKD', s)
    return ''.join(c for c in s if not unicodedata.combining(c))


def keep_alt(a, seen):
    if len(a) > 40 or re.search(r'[0-9=()/,;]', a):
        return False
    f = fold(a)
    if f in seen:
        return False
    seen.add(f)
    return True


def main(data_dir, rg_csv, out):
    buckets = {}
    with open(rg_csv, encoding='utf-8') as fh:
        for r in csv.DictReader(fh):
            lat, lon = float(r['lat']), float(r['lon'])
            buckets.setdefault((r['cc'], round(lat), round(lon)), []).append((lat, lon, fold(r['name']), r['admin1']))

    def region_of(cc, name, lat, lon):
        # Same country, within ~10 km; a row with the same name wins, else the nearest row.
        near = [b for dy in (-1, 0, 1) for dx in (-1, 0, 1) for b in buckets.get((cc, round(lat) + dy, round(lon) + dx), [])
                if abs(b[0] - lat) < 0.1 and abs(b[1] - lon) < 0.1 and b[3]]
        if not near:
            return ''
        near.sort(key=lambda b: (b[2] != fold(name), (b[0] - lat) ** 2 + (b[1] - lon) ** 2))
        return near[0][3]

    cities = dict(json.load(open(f'{data_dir}/cities15000.json', encoding='utf-8')))
    for k, c in json.load(open(f'{data_dir}/cities5000.json', encoding='utf-8')).items():
        if c['countrycode'] == 'TR':
            cities[k] = c

    countries = json.load(open(f'{data_dir}/countries.json', encoding='utf-8'))
    lines = []
    for code, c in sorted(countries.items()):
        lines.append(f"#C\t{code}\t{'Türkiye' if code == 'TR' else c['name']}")

    for c in sorted(cities.values(), key=lambda c: -c['population']):
        cc, name = c['countrycode'], c['name']
        if cc == 'TR':
            # GeoNames' main name is the English spelling ("Istanbul"); prefer the Turkish one ("İstanbul").
            turkish = [a for a in c['alternatenames'] if fold(a) == fold(name) and TURKISH_LETTERS & set(a)]
            name = turkish[0] if turkish else name
        region = region_of(cc, c['name'], c['latitude'], c['longitude'])
        if cc == 'TR':
            region = TR_REGIONS.get(region, region)
        seen = {fold(name)}
        alts = [a for a in c['alternatenames'] if keep_alt(a, seen)]
        lines.append('\t'.join([name, region, cc, f"{c['latitude']:.2f}", f"{c['longitude']:.2f}", str(c['population']), '|'.join(alts)]))

    with gzip.open(out, 'wt', encoding='utf-8', compresslevel=9) as fh:
        fh.write('\n'.join(lines) + '\n')
    print(len(lines), 'lines')


if __name__ == '__main__':
    main(*sys.argv[1:4])
