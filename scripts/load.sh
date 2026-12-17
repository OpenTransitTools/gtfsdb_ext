#
# load gtfsdb spatial db for OTT
# *note*: requires the ott db to exist 
#
LOADDIR=`dirname $0`
. $LOADDIR/base.sh
. $LOADDIR/shapes.sh
. $LOADDIR/schemas.sh
. $LOADDIR/views.sh

effective_date=${1:-"today"}
required_feed=${2:-"TRIMET"}

# make dir for shared stops data, etc...
ext_data_dir="${LOADDIR}/../data/${required_feed,,}"
if [ ! $ext_data_dir ]; then
  # the ,, to lower above does not work on Mac
  ext_data_dir="${LOADDIR}/../data/${required_feed}"
fi
echo mkdir $ext_data_dir
mkdir -p $ext_data_dir
chmod 755 $ext_data_dir

# load the db
chk=${GTFS_DIR}/${required_feed}.gtfs.zip
if [ -f $chk ]; then
  echo "INFO: starting the load as file $chk *does* exist."

  echo "step 0: remove old .sql files from gtfs dir"
  echo "*******************************************"
  rm -f ${GTFS_DIR}/*.sql ${GTFS_DIR}/*schema ${GTFS_DIR}/*views

  echo "step 1: patch CTRAN_FLEX, etc..."
  echo "********************************"
  $LOADDIR/patch_gtfs.sh

  echo "step 2: create *current* schema (in addition to gtfs agency schemas)"
  echo "********************************************************************"
  make_schema "current"
  load_schemas

  echo "step 3: load gtfs feeds into gtfsdb (run from gtfsdb_ext/ home dir)"
  echo "*******************************************************************"
  cd $LOADDIR/../
  for f in ${GTFS_DIR}/*gtfs.zip
  do
    name=$(feed_name_from_zip $f)

    if [ ${name} == "trimet" ] || [ ${name} == "other-agency-here" ]; then
      # process current tables, so load then do the current tables
      cmd="poetry run gtfsdb-load -c -ct -g -d $ott_url -s ${name} ${f}"
      echo "  $cmd"
      eval $cmd

      # reload the current tables
      # note: "-rid a b" will get rid of route_id appended a, ala 200a -> 200
      cmd="poetry run gtfsdb-current-load -rid a b -g -d $ott_url -s ${name} ${effective_date}"
      echo "  $cmd"
      eval $cmd
    else
      # put all gtfs stops and routes data in current tables
      cmd="poetry run gtfsdb-load -c -cta -g -d $ott_url -s ${name} ${f}"
      echo "  $cmd"
      eval $cmd
    fi
    sleep 1
  done
  cd -
  echo; echo;

  echo "step 4: grab and load the shape (.sql) files, ala the trimet rail dashed-lines"
  echo "******************************************************************************"
  get_shps
  load_shps
  $LOADDIR/shp_to_sql.sh
  $LOADDIR/shp_sql_load.sh
  echo

  echo "step 5: load the shared stops data "
  echo "***********************************************************************"
  cd $LOADDIR/../

  echo " step 5a: curl the shared stops"
  SSCSV="${ext_data_dir}/shared_stops_mapping.csv"
  rm -f $SSCSV
  curl "https://developer.trimet.org/ws/v3/sharedStops?csv=true&appid=8CBD14D520C6026CC7EEE56A9" > $SSCSV
  echo

  echo " step 5b: load / update shared stops"
  cmd="poetry run update-shared-stops -s ${required_feed} -d $ott_url ${SSCSV}"
  echo $cmd
  eval $cmd

  cd -
  echo; echo;

  # TODO ... maybe? replace #6 and #7 with export/geoserver.sh (keep load_views tho)
  echo "step 6: create the 'current' views, etc..."
  echo "  NOTE: we need views to run after shared-stops, as we then exclude shared stops"
  echo "**********************************************************"
  make_views ${GTFS_DIR} ${ext_data_dir}
  copy_views ${GTFS_DIR} ${ext_data_dir}
  load_views
  echo;  echo;

  echo "step 7: export the agency data for deploy to other servers"
  echo "**********************************************************"
  for f in ${GTFS_DIR}/*gtfs.zip
  do
    name=$(feed_name_from_zip $f)
    dump="$pg_dump $db -n ${name} > ${GTFS_DIR}/${name}.sql"
    echo $dump
    eval $dump
  done
  echo; echo;
else
  echo "WARN: not loading as file $chk *does not* exist."
fi
